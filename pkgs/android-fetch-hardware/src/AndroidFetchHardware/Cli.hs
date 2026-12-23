-- | 繋がっている全ての端末の情報を出す。
--
-- 端末はUSBデバッグを許可しておく。
-- 複数の端末が繋がっていれば、全ての端末の分を空行で区切って出す。
module AndroidFetchHardware.Cli
  ( run
  ) where

import AndroidFetchHardware.Adb (connectedDevices)
import AndroidFetchHardware.Describe (describe)
import Data.Text qualified as T
import Data.Text.IO.Utf8 qualified as TO
import Himari

run :: (MonadIO m, MonadLogger m, MonadThrow m) => m ()
run = do
  serials <- connectedDevices
  when (null serials) do
    logErrorN "使える端末が繋がっていません"
    throwM (ExitFailure 1)
  blocks <- traverse describe serials
  liftIO (TO.putStr (T.intercalate "\n" (T.unlines <$> blocks)))
