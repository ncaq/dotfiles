-- | テストで、ログを端末へ出さずに集める。
module Capture
  ( runCapturing
  ) where

import Himari

-- | ログを端末へ出さずに集めて、結果と共に返す。
--
-- `ExitCode`の例外で終わった時も、それまでのログを見られるように結果は`Either`で返す。
-- 並列に動く購読もログを出すので、集めるのは不可分な更新にする。
runCapturing :: (MonadIO m) => Himari SimpleEnv a -> m (Either ExitCode a, [Text])
runCapturing action = do
  logs <- newIORef []
  let record message = atomicModifyIORef' logs \old -> (old <> [convert (fromLogStr message)], ())
  result <- runSimpleEnvWith (\_ _ _ -> record) (try action)
  (result,) <$> readIORef logs
