-- | 主鍵の秘密鍵を置いている鍵束への操作。
--
-- 主鍵はUSBメモリのような普段は繋がないところの鍵束に置いている。
-- 環境変数の`GNUPGHOME`を書き換えずに、gpgとgpgconfの両方へ`--homedir`で渡す。
-- 普段の鍵束とそのagentには触らない。
--
-- # agentを自分で起動する
--
-- gpg-vaultは`/etc/gnupg/gpg.conf`に`no-autostart`を書いていて、
-- これは`--homedir`を変えたgpgにも効く。
-- そのままではgpgがagentを起動せずに「agentが動いていない」と言って止まるので、
-- `gpgconf --launch`で先に起動しておく。
-- 終わる時には止める。
-- パスフレーズはこちらが持っていてagentのキャッシュに頼らないので、残しておく利点が無い。
--
-- # パスフレーズ
--
-- `GpgEarendel.Pinentry`で1回だけ受け取り、gpgへは`--pinentry-mode loopback`で標準入力から渡す。
-- 引数やファイルには書かない。
-- 受け取った直後に主鍵の秘密鍵の書き出しを試して、誤っていれば聞き直す。
-- 鍵束を書き換える前に誤りに気付くためである。
module GpgEarendel.Offline
  ( Offline
  , OfflineError (..)
  , withOffline
  , exportPublic
  , addSubkey
  , exportSecretSubkeys
  ) where

import Data.ByteString.Lazy qualified as BL
import Data.List qualified as L
import Data.Text.Encoding qualified as TE
import GpgEarendel.Colon (Record (..), field, parseRecords)
import GpgEarendel.Gpg (gpgEnvironment)
import GpgEarendel.Pinentry (Passphrase, Prompt (..), askPassphrase, unPassphrase)
import GpgEarendel.Status (Status (..), errorCode, parseStatuses)
import GpgEarendel.Subkey
  ( Algorithm
  , Capability
  , Expiration
  , algorithmArgument
  , expirationArgument
  , usageArgument
  )
import Himari
import System.Process.Typed qualified as Process

-- | 主鍵の秘密鍵を置いている鍵束。
--
-- 構築子は公開せず、`withOffline`で作る。
-- agentが動いていて、パスフレーズが正しいと確かめたものだけを渡すためである。
data Offline = Offline
  { home :: FilePath
  , environment :: [(String, String)]
  , passphrase :: Passphrase
  , fingerprint :: Text
  -- ^ 主鍵のフィンガープリント。
  }

data OfflineError
  = -- | 鍵束のディレクトリが無い。
    HomeNotFound FilePath
  | -- | 鍵束に主鍵の秘密鍵が無い。
    PrimarySecretNotFound FilePath Text
  | -- | パスフレーズを続けて誤った。
    BadPassphrase
  | -- | gpgが失敗した。
    OfflineGpgFailed [String] ExitCode Text
  | -- | 副鍵を足したのに、gpgが足した鍵のフィンガープリントを知らせなかった。
    CreatedKeyNotReported Text
  | -- | 書き出す先が既にある。
    OutputExists FilePath
  | -- | 書き出したファイルにある副鍵が、頼んだものと違う。
    UnexpectedExport FilePath [Text] [Text]
  deriving stock (Eq, Show)

instance Exception OfflineError where
  displayException = \case
    HomeNotFound home -> "鍵束のディレクトリがありません: " <> home
    PrimarySecretNotFound home fingerprint ->
      home <> "に主鍵" <> convert fingerprint <> "の秘密鍵がありません"
    BadPassphrase -> "パスフレーズが誤っています"
    OfflineGpgFailed args code message ->
      "gpgが失敗しました("
        <> show code
        <> "): gpg "
        <> unwords args
        <> "\n"
        <> convert message
    CreatedKeyNotReported output ->
      "gpgが足した副鍵のフィンガープリントを知らせませんでした:\n" <> convert output
    OutputExists path -> path <> "は既にあります。上書きしないので、消すか別の名前にしてください"
    UnexpectedExport path expected actual ->
      path
        <> "に書き出された副鍵が頼んだものと違います。頼んだもの: "
        <> unwords (fmap convert expected)
        <> " 書き出されたもの: "
        <> unwords (fmap convert actual)

-- | パスフレーズを聞き直す回数の上限。
maxAttempts :: Int
maxAttempts = 3

-- | 鍵束のagentを起動し、パスフレーズを受け取って確かめてから、`action`を実行する。
--
-- `fingerprint`は主鍵のフィンガープリントで、その秘密鍵が鍵束に無ければ聞く前に止める。
withOffline
  :: (MonadLogger m, MonadThrow m, MonadUnliftIO m)
  => FilePath
  -- ^ 鍵束のディレクトリ。
  -> NonEmpty FilePath
  -- ^ pinentryのプログラム。先頭から試し、起動できなければ次のものを使う。
  -> Text
  -> (Offline -> m a)
  -> m a
withOffline home pinentry fingerprint action = do
  homeExists <- doesDirectoryExist home
  unless homeExists (throwM (HomeNotFound home))
  environment <- gpgEnvironment
  let gpgconf verb =
        runProcess_
          (Process.setEnv environment (proc "gpgconf" ["--homedir", home, verb, "gpg-agent"]))
  bracket_ (gpgconf "--launch") (gpgconf "--kill") do
    let plain = Plain{home, environment}
    secrets <-
      try (runGpg plain "" ["--with-colons", "--list-secret-keys", convert fingerprint])
        >>= \case
          Right out -> parseRecords out
          -- 鍵が無い時にgpgは失敗で終わる。
          Left OfflineGpgFailed{} -> pure []
          Left e -> throwM e
    -- 15番目の欄が`#`の行は、公開鍵だけがあって秘密鍵が無いことを表す。
    let hasSecret =
          or
            [ field 10 r == fingerprint && field 15 p /= "#"
            | (p, r) <- zip secrets (drop 1 secrets)
            , p.kind == "sec"
            , r.kind == "fpr"
            ]
    unless hasSecret (throwM (PrimarySecretNotFound home fingerprint))
    passphrase <- verifiedPassphrase plain pinentry fingerprint
    action Offline{home, environment, passphrase, fingerprint}

-- | パスフレーズ無しでgpgを呼ぶのに要るもの。
data Plain = Plain
  { home :: FilePath
  , environment :: [(String, String)]
  }

-- | パスフレーズを受け取り、主鍵の秘密鍵の書き出しを試して確かめる。
--
-- 書き出したものは捨てる。
-- 誤っていれば、そのことを添えて聞き直す。
verifiedPassphrase
  :: (MonadLogger m, MonadThrow m, MonadUnliftIO m)
  => Plain
  -> NonEmpty FilePath
  -> Text
  -> m Passphrase
verifiedPassphrase plain pinentry fingerprint = go maxAttempts Nothing
 where
  description = "主鍵" <> fingerprint <> "のパスフレーズ"
  go :: (MonadLogger m, MonadThrow m, MonadUnliftIO m) => Int -> Maybe Text -> m Passphrase
  go remaining errorMessage
    | remaining <= 0 = throwM BadPassphrase
    | otherwise = do
        passphrase <- askPassphrase pinentry Prompt{description, errorMessage}
        let args =
              loopbackArgs
                <> ["--status-fd", "1", "--yes", "--output", "/dev/null"]
                <> ["--export-secret-keys", convert fingerprint <> "!"]
        (code, out, err) <- runGpgRaw plain (passphraseInput passphrase) args
        statuses <- parseStatuses (TE.decodeUtf8Lenient out)
        if
          | code == ExitSuccess -> pure passphrase
          | isBadPassphrase statuses -> go (remaining - 1) (Just "パスフレーズが誤っています")
          | otherwise -> throwM (OfflineGpgFailed args code (TE.decodeUtf8Lenient err))

-- | gpgの状態の行に、パスフレーズの誤りを表す失敗があるか。
--
-- 失敗の種類が`GPG_ERR_BAD_PASSPHRASE`の11になる。
isBadPassphrase :: [Status] -> Bool
isBadPassphrase statuses = or [errorCode number == 11 | Failed _ number <- statuses]

-- | パスフレーズを標準入力から読ませる引数。
loopbackArgs :: [String]
loopbackArgs = ["--pinentry-mode", "loopback", "--passphrase-fd", "0"]

-- | gpgが標準入力の1行目としてパスフレーズを読めるようにする。
passphraseInput :: Passphrase -> ByteString
passphraseInput passphrase = TE.encodeUtf8 (unPassphrase passphrase) <> "\n"

plainOf :: Offline -> Plain
plainOf offline = Plain{home = offline.home, environment = offline.environment}

-- | 主鍵の証明書の公開鍵を、ASCII Armorで書き出す。
exportPublic :: (MonadLogger m, MonadThrow m, MonadUnliftIO m) => Offline -> m ByteString
exportPublic offline =
  runGpgBytes (plainOf offline) "" ["--armor", "--export", convert offline.fingerprint]

-- | 主鍵に副鍵を足して、足した副鍵のフィンガープリントを返す。
--
-- 冪等ではなく、呼ぶたびに副鍵が増える。
-- 足した副鍵は、一覧の末尾を見るのではなく、gpgの状態の行の`KEY_CREATED`から取る。
addSubkey
  :: (MonadLogger m, MonadThrow m, MonadUnliftIO m)
  => Offline
  -> Algorithm
  -> Capability
  -> Expiration
  -> m Text
addSubkey offline algorithm capability expiration = do
  out <-
    runGpg
      (plainOf offline)
      (passphraseInput offline.passphrase)
      ( loopbackArgs
          <> ["--status-fd", "1", "--quick-add-key", convert offline.fingerprint]
          <> [ algorithmArgument algorithm
             , usageArgument capability
             , expirationArgument expiration
             ]
      )
  statuses <- parseStatuses out
  case [created | KeyCreated created <- statuses] of
    [created] -> pure created
    _ -> throwM (CreatedKeyNotReported out)

-- | 副鍵の秘密鍵を、ASCII Armorでファイルへ書き出す。
--
-- 書き出したものは主鍵と同じパスフレーズで保護されたままになる。
-- ファイルはgpgが本人しか読めない権限で作る。
-- gpgはbatchでは既にあるファイルを黙って上書きし、無い鍵を頼まれても成功で終わるので、
-- 前後でこちらが確かめる。
exportSecretSubkeys
  :: (MonadLogger m, MonadThrow m, MonadUnliftIO m) => Offline -> FilePath -> [Text] -> m ()
exportSecretSubkeys offline output fingerprints = do
  outputExists <- doesPathExist output
  when outputExists (throwM (OutputExists output))
  let plain = plainOf offline
  -- 末尾の`!`が無いと、gpgが同じ主鍵の他の副鍵まで書き出す。
  void
    ( runGpgBytes
        plain
        (passphraseInput offline.passphrase)
        ( loopbackArgs
            <> ["--armor", "--output", output, "--export-secret-subkeys"]
            <> fmap (\f -> convert f <> "!") fingerprints
        )
    )
  exported <- doesFileExist output
  records <-
    if exported
      then runGpg plain "" ["--with-colons", "--show-keys", output] >>= parseRecords
      else pure []
  let actual =
        [ field 10 r
        | (p, r) <- zip records (drop 1 records)
        , p.kind == "ssb"
        , r.kind == "fpr"
        ]
  unless (L.sort actual == L.sort fingerprints) do
    throwM (UnexpectedExport output fingerprints actual)

-- | 鍵束でgpgを呼んで、標準出力を文字列として返す。
runGpg
  :: (MonadLogger m, MonadThrow m, MonadUnliftIO m) => Plain -> ByteString -> [String] -> m Text
runGpg plain input args = TE.decodeUtf8Lenient <$> runGpgBytes plain input args

-- | 鍵束でgpgを呼んで、標準出力をそのまま返す。
runGpgBytes
  :: (MonadLogger m, MonadThrow m, MonadUnliftIO m)
  => Plain
  -> ByteString
  -> [String]
  -> m ByteString
runGpgBytes plain input args = do
  (code, out, err) <- runGpgRaw plain input args
  case code of
    ExitSuccess -> pure out
    ExitFailure _ -> throwM (OfflineGpgFailed args code (TE.decodeUtf8Lenient err))

-- | 鍵束でgpgを呼んで、終了コードと標準出力と標準エラー出力を返す。
--
-- 引数はログに出すが、標準入力はパスフレーズなので出さない。
runGpgRaw
  :: (MonadLogger m, MonadUnliftIO m)
  => Plain
  -> ByteString
  -> [String]
  -> m (ExitCode, ByteString, ByteString)
runGpgRaw plain input args = do
  let fullArgs = ["--batch", "--homedir", plain.home] <> args
  logDebugN ("gpg " <> convert (unwords fullArgs))
  (code, out, err) <-
    readProcess
      ( proc "gpg" fullArgs
          & Process.setEnv plain.environment
          & setStdin (byteStringInput (BL.fromStrict input))
      )
  pure (code, BL.toStrict out, BL.toStrict err)
