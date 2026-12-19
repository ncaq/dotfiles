-- | 送り先と話す外のコマンドの呼び出し。
module GpgEarendel.Publish.Tool
  ( runTool
  ) where

import Data.ByteString.Lazy qualified as BL
import Data.Text.Encoding qualified as TE
import GpgEarendel.Publish.Error (PublishError (..))
import Himari

-- | コマンドを呼んで、標準出力をそのまま返す。
runTool
  :: (MonadLogger m, MonadThrow m, MonadUnliftIO m) => FilePath -> [String] -> m ByteString
runTool program args = do
  logDebugN (convert (unwords (program : args)))
  (code, out, err) <- readProcess (proc program args)
  case code of
    ExitSuccess -> pure (BL.toStrict out)
    -- エラーの文は人が読むためのものなので、UTF-8として読めないバイトがあっても置き換えて読む。
    ExitFailure _ ->
      throwM (ToolFailed program args code (TE.decodeUtf8Lenient (BL.toStrict (err <> out))))
