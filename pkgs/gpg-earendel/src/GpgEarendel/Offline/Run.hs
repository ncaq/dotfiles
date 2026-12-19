-- | 主鍵の鍵束でのgpgの呼び出し。
--
-- 環境変数の`GNUPGHOME`を書き換えずに、`--homedir`で鍵束を渡す。
-- パスフレーズは引数やファイルには書かず、`--pinentry-mode loopback`で標準入力から渡す。
module GpgEarendel.Offline.Run
  ( Home (..)
  , runGpg
  , runGpgBytes
  , runGpgRaw
  , loopbackArgs
  , passphraseInput
  ) where

import Data.ByteString.Lazy qualified as BL
import Data.Text.Encoding qualified as TE
import GpgEarendel.Offline.Error (OfflineError (..))
import GpgEarendel.Pinentry.Passphrase (Passphrase, unPassphrase)
import Himari
import System.Process.Typed qualified as Process

-- | gpgを呼ぶ鍵束と環境変数。
data Home = Home
  { directory :: FilePath
  , environment :: [(String, String)]
  }

-- | パスフレーズを標準入力から読ませる引数。
loopbackArgs :: [String]
loopbackArgs = ["--pinentry-mode", "loopback", "--passphrase-fd", "0"]

-- | gpgが標準入力の1行目としてパスフレーズを読めるようにする。
passphraseInput :: Passphrase -> ByteString
passphraseInput passphrase = TE.encodeUtf8 (unPassphrase passphrase) <> "\n"

-- | 鍵束でgpgを呼んで、標準出力を文字列として返す。
runGpg
  :: (MonadLogger m, MonadThrow m, MonadUnliftIO m) => Home -> ByteString -> [String] -> m Text
runGpg home input args = TE.decodeUtf8Lenient <$> runGpgBytes home input args

-- | 鍵束でgpgを呼んで、標準出力をそのまま返す。
runGpgBytes
  :: (MonadLogger m, MonadThrow m, MonadUnliftIO m)
  => Home
  -> ByteString
  -> [String]
  -> m ByteString
runGpgBytes home input args = do
  (code, out, err) <- runGpgRaw home input args
  case code of
    ExitSuccess -> pure out
    ExitFailure _ -> throwM (OfflineGpgFailed args code (TE.decodeUtf8Lenient err))

-- | 鍵束でgpgを呼んで、終了コードと標準出力と標準エラー出力を返す。
--
-- 引数はログに出すが、標準入力はパスフレーズなので出さない。
runGpgRaw
  :: (MonadLogger m, MonadUnliftIO m)
  => Home
  -> ByteString
  -> [String]
  -> m (ExitCode, ByteString, ByteString)
runGpgRaw home input args = do
  let fullArgs = ["--batch", "--homedir", home.directory] <> args
  logDebugN ("gpg " <> convert (unwords fullArgs))
  (code, out, err) <-
    readProcess
      ( proc "gpg" fullArgs
          & Process.setEnv home.environment
          & setStdin (byteStringInput (BL.fromStrict input))
      )
  pure (code, BL.toStrict out, BL.toStrict err)
