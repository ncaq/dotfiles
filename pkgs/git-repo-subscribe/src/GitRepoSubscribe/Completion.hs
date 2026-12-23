-- | 1つのリポジトリの購読を終えた結果と、そこから決めるこのコマンドの終了コード。
module GitRepoSubscribe.Completion
  ( Completion (..)
  , completionExitCode
  ) where

import GitRepoSubscribe.Outcome (Outcome)
import Himari

-- | 1つのリポジトリの購読を終えた結果。
data Completion
  = -- | 最後まで処理した。安全に更新できずに飛ばした時も含む。
    Completed Outcome
  | -- | 失敗した。理由はログに出してある。
    Failed
  deriving stock (Eq, Show)

-- | 全てのリポジトリの購読の結果から、このコマンドの終了コードを決める。
--
-- 1つでも失敗していれば`ExitFailure 1`にする。
-- systemdのユニットとして動かす時に、失敗をユニットの状態として残すためである。
-- 更新を飛ばしただけのものは想定のうちなので成功として扱う。
-- 一時的な通信の不調などで呼び出し側の処理全体を止めないためである。
completionExitCode :: (Foldable t) => t Completion -> ExitCode
completionExitCode completions
  | Failed `elem` completions = ExitFailure 1
  | otherwise = ExitSuccess
