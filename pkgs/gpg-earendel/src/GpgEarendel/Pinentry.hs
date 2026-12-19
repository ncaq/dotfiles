-- | pinentryを直接呼んで、パスフレーズを受け取る。
--
-- gpg-agentにpinentryを呼ばせずに自分で呼ぶのは、入力を1回で済ませるためである。
-- 副鍵を足す時、gpgは新しい鍵を主鍵と同じパスフレーズで保護するために、
-- キャッシュを無視してagentへ問い合わせる。
-- agentのpinentryに任せると、副鍵を1つ足すたびと、秘密鍵を書き出すたびに入力することになる。
-- 受け取ったパスフレーズは`GpgEarendel.Offline`がgpgへloopbackで渡す。
--
-- - `GpgEarendel.Pinentry.Passphrase`: 受け取ったパスフレーズ
-- - `GpgEarendel.Pinentry.Assuan`: pinentryとのやり取りの読み書き
-- - `GpgEarendel.Pinentry.Terminal`: pinentryへ知らせる端末の情報
module GpgEarendel.Pinentry
  ( Prompt (..)
  , PinentryError (..)
  , askPassphrase
  , defaultPrograms
  ) where

import Data.List.NonEmpty (NonEmpty (..))
import Data.Text.Encoding qualified as TE
import GpgEarendel.Pinentry.Assuan
  ( Reply (..)
  , escapeArgument
  , readReply
  , refusalCode
  , sendLine
  )
import GpgEarendel.Pinentry.Passphrase (Passphrase, fromText)
import GpgEarendel.Pinentry.Terminal (terminalOptions)
import Himari
import System.Process.Typed qualified as Process

-- | pinentryに出す文。
data Prompt = Prompt
  { description :: Text
  -- ^ 何のパスフレーズを求めているかの説明。
  , errorMessage :: Maybe Text
  -- ^ 前の入力が誤っていた時に出す文。
  }
  deriving stock (Eq, Show)

data PinentryError
  = -- | 入力が取り消された。
    InputCancelled
  | -- | pinentryが失敗を返した。
    PinentryFailed Text
  | -- | pinentryを起動できないか、起動してすぐに終わった。
    PinentryUnavailable FilePath
  | -- | pinentryが応答の途中で終わった。
    PinentryClosed
  | -- | パスフレーズに改行がある。gpgへは1行で渡すので扱えない。
    MultilinePassphrase
  | -- | パスフレーズがUTF-8として読めない。
    InvalidPassphraseEncoding
  deriving stock (Eq, Show)

instance Exception PinentryError where
  displayException = \case
    InputCancelled -> "パスフレーズの入力が取り消されました"
    PinentryFailed message -> "pinentryが失敗しました: " <> convert message
    PinentryUnavailable program -> program <> "を起動できません"
    PinentryClosed -> "pinentryが応答の途中で終わりました"
    MultilinePassphrase -> "改行のあるパスフレーズは扱えません"
    InvalidPassphraseEncoding -> "pinentryが返したパスフレーズがUTF-8として読めません"

-- | 既定で試すpinentryを、試す順に並べる。
--
-- 画面があればQtのものを先に試し、起動できなければcursesのものを使う。
-- moshやtmuxの中のように、`DISPLAY`が残っていても画面へ繋がらない環境があるためである。
-- 画面が無ければcursesのものだけを使う。
--
-- GNOMEのpinentryは画面全体を掴んで他の操作を止めるので使わない。
-- どちらも`package.nix`が`PATH`へ足している。
defaultPrograms :: (MonadIO m) => m (NonEmpty FilePath)
defaultPrograms = do
  display <- lookupEnv "DISPLAY"
  wayland <- lookupEnv "WAYLAND_DISPLAY"
  pure
    if any (maybe False (not . null)) [display, wayland]
      then "pinentry-qt" :| ["pinentry-curses"]
      else "pinentry-curses" :| []

-- | pinentryを起動して、パスフレーズを1つ受け取る。
--
-- `programs`を先頭から試し、起動できなかった時だけ次のものを試す。
-- 入力の取り消しのように、起動できた後の失敗では次を試さない。
askPassphrase
  :: (MonadLogger m, MonadThrow m, MonadUnliftIO m) => NonEmpty FilePath -> Prompt -> m Passphrase
askPassphrase (program :| rest) prompt =
  try (askWith program prompt) >>= \case
    Right passphrase -> pure passphrase
    Left (PinentryUnavailable _)
      | next : others <- rest -> do
          logWarnN (convert program <> "を起動できないので、" <> convert next <> "を使います")
          askPassphrase (next :| others) prompt
    Left e -> throwM e

-- | 1つのpinentryを起動して、パスフレーズを1つ受け取る。
askWith :: (MonadThrow m, MonadUnliftIO m) => FilePath -> Prompt -> m Passphrase
askWith program prompt = do
  options <- terminalOptions
  let config =
        proc program []
          & Process.setStdin Process.createPipe
          & Process.setStdout Process.createPipe
  -- やり取りの途中の失敗は、例外のまま外へ出さずに値として持ち出す。
  -- 例外で抜けるとpinentryを止めにいくことになり、
  -- 自分で終わりかけているpinentryと重なると、終了の状態を取り損ねて別の失敗に化ける。
  -- 標準入力を閉じてpinentryが自分で終わるのを待ってから、持ち出した失敗を投げ直す。
  outcome <-
    -- プログラムが見つからない時は、起動の時点で失敗する。
    handleIO (const (pure (Left (PinentryUnavailable program)))) do
      Process.withProcessWait config \process -> do
        let input = Process.getStdin process
        -- 終わったpinentryへ書き込むと入出力の失敗になる。
        outcome <-
          try
            ( handleIO
                (const (throwM PinentryClosed))
                (converse program prompt options input (Process.getStdout process))
            )
        void (tryIO (hClose input))
        pure outcome
  either throwM pure outcome

-- | 起動したpinentryへ命令を送って、パスフレーズを受け取る。
converse
  :: (MonadIO m, MonadThrow m) => FilePath -> Prompt -> [Text] -> Handle -> Handle -> m Passphrase
converse program prompt options input output = do
  -- 起動した時の挨拶。
  -- 画面へ繋げないQtのpinentryのように、挨拶の前に終わるものは起動できなかったものとして扱う。
  readReply output >>= \case
    Accepted _ -> pure ()
    Refused failure -> failed failure
    Closed -> throwM (PinentryUnavailable program)
  -- 端末や文字コードの知らせは、対応していないpinentryが断っても構わない。
  for_ options \option -> hint ("OPTION " <> option)
  command "SETTITLE gpg-earendel"
  command ("SETDESC " <> escapeArgument prompt.description)
  command "SETPROMPT Passphrase:"
  for_ prompt.errorMessage \message -> command ("SETERROR " <> escapeArgument message)
  result <- request "GETPIN"
  hint "BYE"
  case result of
    Right bytes -> case TE.decodeUtf8' bytes of
      Left _ -> throwM InvalidPassphraseEncoding
      Right text -> maybe (throwM MultilinePassphrase) pure (fromText text)
    Left failure
      -- `GPG_ERR_CANCELED`と`GPG_ERR_FULLY_CANCELED`。
      | Just code <- refusalCode failure, code `elem` [99, 198] -> throwM InputCancelled
      | otherwise -> failed failure
 where
  failed :: (MonadThrow m) => ByteString -> m a
  failed = throwM . PinentryFailed . TE.decodeUtf8Lenient
  -- 命令を送って、応答の値か、断られた理由を返す。
  request line =
    sendLine input line >>= const (readReply output) >>= \case
      Accepted values -> pure (Right values)
      Refused failure -> pure (Left failure)
      Closed -> throwM PinentryClosed
  -- 断られたら失敗にする命令。
  command line = request line >>= either failed (const (pure ()))
  -- 断られても構わない命令。
  hint line = void (request line)
