-- | 転送するコマンドの子プロセスの起動。
module NixCachePushNcaq.Process
  ( runWithVariables
  ) where

import Himari
import System.Process.Typed qualified

-- | 環境変数を足して子プロセスを実行し、終了コードを返す。
--
-- 復号したトークンやその置き場所を、引数に書かずに渡すために使う。
-- 引数は`/proc`から他のユーザにも見える。
-- 同じ名前の環境変数は足したもので置き換える。
-- 他の環境変数と標準入出力はこのプロセスのものを引き継ぐ。
runWithVariables :: (MonadIO m) => [(String, String)] -> ProcessConfig i o e -> m ExitCode
runWithVariables variables config = do
  inherited <- getEnvironment
  runProcess
    ( System.Process.Typed.setEnv
        (variables <> filter ((`notElem` (fst <$> variables)) . fst) inherited)
        config
    )
