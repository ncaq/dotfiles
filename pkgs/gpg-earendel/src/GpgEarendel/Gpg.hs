-- | gpgの呼び出し。
--
-- 公開鍵のファイルを、空の一時的な鍵束へ取り込んでから読む。
-- 普段の鍵束を触らないためである。
-- `--show-keys`なら取り込まずに読めるが、署名の検証と`--edit-key`と`--export-ssh-key`は、
-- 鍵束にある鍵にしか使えない。
module GpgEarendel.Gpg
  ( GpgError (..)
  , readKeyring
  ) where

import Data.ByteString.Lazy qualified as BL
import Data.Text.Encoding qualified as TE
import GpgEarendel.Certificate (Keyring (..))
import GpgEarendel.Colon (parseRecords)
import GpgEarendel.Listing (Lookup (..), parseCertificates, parseUserIdDetails)
import GpgEarendel.Ssh (parseSshKey)
import Himari
import System.Process.Typed qualified as Process

data GpgError
  = -- | gpgが失敗した。
    GpgFailed [String] ExitCode Text
  | -- | gpgの出力がUTF-8として読めない。
    InvalidOutput [String]
  deriving stock (Eq, Show)

instance Exception GpgError where
  displayException = \case
    GpgFailed args code message ->
      "gpgが失敗しました("
        <> show code
        <> "): gpg "
        <> unwords args
        <> "\n"
        <> convert message
    InvalidOutput args -> "gpgの出力がUTF-8として読めません: gpg " <> unwords args

-- | 公開鍵のファイルを読む。
readKeyring :: (MonadLogger m, MonadThrow m, MonadUnliftIO m) => FilePath -> m Keyring
readKeyring path = withSystemTempDirectory "gpg-earendel" \home -> do
  environment <- gpgEnvironment
  let gpg = runGpg environment home
  void (gpg ["--import", path])
  listing <-
    gpg ["--with-colons", "--fixed-list-mode", "--with-keygrip", "--with-key-data", "--check-sigs"]
      >>= parseRecords
  certificates <-
    parseCertificates
      Lookup
        { userIdDetails = \fingerprint ->
            gpg ["--with-colons", "--edit-key", convert fingerprint, "quit"] >>= parseUserIdDetails
        , -- 末尾の`!`が無いと、gpgが同じ主鍵の別の副鍵を選ぶことがある。
          -- 付けると失効や期限切れの鍵でもそのまま書き出すが、
          -- 失効した鍵では`parseCertificates`がそもそも引かない。
          sshKey = \fingerprint ->
            gpg ["--export-ssh-key", convert fingerprint <> "!"] >>= parseSshKey
        }
      listing
  pure Keyring{certificates}

-- | gpgを呼ぶ環境変数。
--
-- 出力の決まり文句が訳されると読めなくなるので、ロケールをC.UTF-8にする。
-- gettextは`LANGUAGE`を`LC_ALL`より優先することがあるので消す。
-- ユーザIDのUTF-8はそのまま出したいので、`C`ではなく`C.UTF-8`にする。
gpgEnvironment :: (MonadIO m) => m [(String, String)]
gpgEnvironment = do
  environment <- getEnvironment
  pure
    ( ("LC_ALL", "C.UTF-8")
        : filter (\(name, _) -> name `notElem` ["LC_ALL", "LANGUAGE"]) environment
    )

-- | 一時的な鍵束でgpgを呼んで、標準出力を返す。
--
-- `--no-autostart`を付けて、gpg-agentを起動させない。
-- 公開鍵だけを扱うのでagentは要らず、起動させると一時的なディレクトリを消した後に残ってしまう。
runGpg
  :: (MonadLogger m, MonadThrow m, MonadUnliftIO m)
  => [(String, String)]
  -> FilePath
  -> [String]
  -> m Text
runGpg environment home args = do
  let fullArgs = ["--batch", "--no-autostart", "--homedir", home] <> args
  logDebugN ("gpg " <> convert (unwords fullArgs))
  (code, out, err) <- readProcess (Process.setEnv environment (proc "gpg" fullArgs))
  case code of
    ExitSuccess -> decode out
    -- エラーの文は人が読むためのものなので、UTF-8として読めないバイトがあっても置き換えて読む。
    -- 厳密に読むと、本来の失敗の原因が出力を読めないことに置き換わってしまう。
    ExitFailure _ -> throwM (GpgFailed args code (TE.decodeUtf8Lenient (BL.toStrict err)))
 where
  decode bytes =
    either (const (throwM (InvalidOutput args))) pure (TE.decodeUtf8' (BL.toStrict bytes))
