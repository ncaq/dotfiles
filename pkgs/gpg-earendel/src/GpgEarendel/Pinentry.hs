-- | pinentryを直接呼んで、パスフレーズを受け取る。
--
-- gpg-agentにpinentryを呼ばせずに自分で呼ぶのは、入力を1回で済ませるためである。
-- 副鍵を足す時、gpgは新しい鍵を主鍵と同じパスフレーズで保護するために、
-- キャッシュを無視してagentへ問い合わせる。
-- agentのpinentryに任せると、副鍵を1つ足すたびと、秘密鍵を書き出すたびに入力することになる。
-- 受け取ったパスフレーズは`GpgEarendel.Offline`がgpgへloopbackで渡す。
--
-- pinentryとのやり取りはAssuanというプロトコルで、1行ずつ命令を送って応答を読む。
-- 形式はlibassuanのマニュアルに書かれている。
module GpgEarendel.Pinentry
  ( Passphrase
  , unPassphrase
  , Prompt (..)
  , PinentryError (..)
  , askPassphrase
  , defaultPrograms
  , unescapeData
  ) where

import Data.ByteString qualified as B
import Data.ByteString.Char8 qualified as B8
import Data.List qualified as L
import Data.List.NonEmpty (NonEmpty (..))
import Data.Text qualified as T
import Data.Text.Encoding qualified as TE
import Himari
import System.Process.Typed qualified as Process

-- | パスフレーズ。
--
-- ログや例外の文に出ないように、`Show`は中身を出さない。
--
-- pinentryはUTF-8で返すので、バイト列ではなく文字列として持つ。
newtype Passphrase = Passphrase Text
  deriving stock (Eq)

instance Show Passphrase where
  show _ = "<passphrase>"

unPassphrase :: Passphrase -> Text
unPassphrase (Passphrase text) = text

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
        outcome <- try (handleIO (const (throwM PinentryClosed)) (converse options process))
        void (tryIO (hClose input))
        pure outcome
  either throwM pure outcome
 where
  converse options process = do
    let input = Process.getStdin process
        output = Process.getStdout process
        send line = liftIO (B.hPut input (TE.encodeUtf8 line <> "\n") *> hFlush input)
        -- 応答を、`OK`か`ERR`が来るまで読む。
        -- `D`の行は値で、長い値は複数の行に分かれて来るので繋げる。
        -- `S`の行と`#`の行は状態の知らせと注釈なので読み飛ばす。
        -- 応答の途中でpinentryが終わっていたら`onClosed`を投げる。
        receive onClosed values = do
          eof <- liftIO (hIsEOF output)
          when eof (throwM onClosed)
          line <- B.dropWhileEnd (== 13) <$> liftIO (B8.hGetLine output)
          if
            | Just value <- B.stripPrefix "D " line ->
                receive onClosed (values <> unescapeData value)
            | line == "OK" || "OK " `B.isPrefixOf` line -> pure (Right values)
            | Just failure <- B.stripPrefix "ERR " line -> pure (Left failure)
            | otherwise -> receive onClosed values
        failed = throwM . PinentryFailed . TE.decodeUtf8Lenient
        command line =
          send line >>= const (receive PinentryClosed "") >>= either failed (const (pure ()))
        -- 端末や文字コードの知らせは、対応していないpinentryが断っても構わない。
        hint line = send line >>= const (void (receive PinentryClosed ""))
    -- 起動した時の挨拶。
    -- 画面へ繋げないQtのpinentryのように、挨拶の前に終わるものは起動できなかったものとして扱う。
    receive (PinentryUnavailable program) "" >>= either failed (const (pure ()))
    for_ options \option -> hint ("OPTION " <> option)
    command "SETTITLE gpg-earendel"
    command ("SETDESC " <> escapeArgument prompt.description)
    command "SETPROMPT Passphrase:"
    for_ prompt.errorMessage \message -> command ("SETERROR " <> escapeArgument message)
    send "GETPIN"
    result <- receive PinentryClosed ""
    hint "BYE"
    case result of
      Right bytes -> case TE.decodeUtf8' bytes of
        Left _ -> throwM InvalidPassphraseEncoding
        Right passphrase
          | T.any (`elem` ['\r', '\n']) passphrase -> throwM MultilinePassphrase
          | otherwise -> pure (Passphrase passphrase)
      Left failure
        -- `GPG_ERR_CANCELED`と`GPG_ERR_FULLY_CANCELED`。番号の上位は失敗の出どころなので落とす。
        | Just code <- errorCode failure, code `elem` [99, 198] -> throwM InputCancelled
        | otherwise -> failed failure
  errorCode :: ByteString -> Maybe Int
  errorCode failure = (`mod` 65536) <$> readMay (B8.unpack (B.takeWhile (/= 32) failure))

-- | cursesのpinentryが端末を開けるように、端末と文字コードを知らせるオプション。
--
-- pinentryの標準入出力はこちらとのやり取りに使うので、端末は名前で渡す必要がある。
-- 画面のpinentryは`DISPLAY`のような環境変数をそのまま受け継ぐ。
terminalOptions :: (MonadUnliftIO m) => m [Text]
terminalOptions = do
  gpgTty <- lookupEnv "GPG_TTY"
  -- 標準入力が端末なら、`/proc/self/fd/0`はその端末を指す。
  stdinTarget <- preview _Right <$> tryIO (getSymbolicLinkTarget "/proc/self/fd/0")
  term <- lookupEnv "TERM"
  locale <- asum <$> traverse lookupEnv ["LC_ALL", "LC_CTYPE", "LANG"]
  let tty = find ("/dev/" `L.isPrefixOf`) (catMaybes [gpgTty, stdinTarget])
  pure
    ( catMaybes
        [ ("ttyname=" <>) . convert <$> tty
        , ("ttytype=" <>) . convert <$> term
        , ("lc-ctype=" <>) . convert <$> locale
        ]
    )

-- | 命令の引数に書けない文字をパーセントで書く。
escapeArgument :: Text -> Text
escapeArgument = T.concatMap \case
  '%' -> "%25"
  '\n' -> "%0A"
  '\r' -> "%0D"
  c -> T.singleton c

-- | `D`の行の値のパーセントの書き方を戻す。
--
-- 16進数として読めないパーセントはそのまま残す。
unescapeData :: ByteString -> ByteString
unescapeData bytes = case B.break (== percent) bytes of
  (plain, rest) -> case B.uncons rest of
    Nothing -> plain
    Just (_, afterPercent)
      | Just byte <- hexByte (B.take 2 afterPercent) ->
          plain <> B.singleton byte <> unescapeData (B.drop 2 afterPercent)
      | otherwise -> plain <> B.singleton percent <> unescapeData afterPercent
 where
  percent = 37
  hexByte :: ByteString -> Maybe Word8
  hexByte pair = case traverse digitToIntMay (B8.unpack pair) of
    Just [high, low] -> Just (fromIntegral (high * 16 + low))
    _ -> Nothing
