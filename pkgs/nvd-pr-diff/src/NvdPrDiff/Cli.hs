-- | 全体の流れと、失敗の終了コードへの変換。
--
-- `app/Main.hs`は環境を用意してここを呼ぶだけにする。
--
-- 評価するのはseminarだけにしている。
-- 他のホストはノイズが多いので当面は含めない。
-- home-managerはseminarのNixOSのトップレベルに含まれるので、別には出さない。
--
-- 比べるのは実機へ入れるトップレベルそのものにしている。
-- ランナでは何もビルドしないので、ランナのCPUで動かないCPU最適化したパッケージを避けなくてよい。
module NvdPrDiff.Cli
  ( host
  , cache
  , run
  ) where

import Himari
import NvdPrDiff.Cache (availabilityPolicy, queryClosure)
import NvdPrDiff.Diff (diffClosures)
import NvdPrDiff.Eval (evalToplevel, fetchBase, repositoryRoot, resolveRevision)
import NvdPrDiff.Failure (CacheFailure, EvalFailure)
import NvdPrDiff.GitHub (GitHubFailure, Upsert, upsertComment)
import NvdPrDiff.Markdown (marker, render)
import NvdPrDiff.Side (Side (..))
import NvdPrDiff.StorePathFailure (StorePathFailure)
import NvdPrDiff.Target (Target (..), TargetFailure, readTarget)

-- | 比較するホスト。
host :: Text
host = "seminar"

-- | クロージャの情報を引くバイナリキャッシュ。
--
-- セルフホステッドランナのCIが、ビルドしたトップレベルをここへ登録している。
cache :: Text
cache = "https://niks3-public.ncaq.net"

-- | 投稿先を読み、両側のトップレベルを求めて比べ、PRコメントへ投稿する。
--
-- 想定している失敗は理由をログに出して`ExitFailure 1`にする。
-- それ以外の例外はこちらの不具合なので変換せずに通す。
run :: (MonadLogger m, MonadThrow m, MonadUnliftIO m) => m Upsert
run =
  handle (report @TargetFailure)
    . handle (report @EvalFailure)
    . handle (report @StorePathFailure)
    . handle (report @CacheFailure)
    . handle (report @GitHubFailure)
    $ do
      target <- readTarget
      repository <- repositoryRoot
      baseRevision <- fetchBase target.baseRef >>= resolveRevision
      headRevision <- resolveRevision "HEAD"
      before <- evalToplevel Base repository baseRevision host
      after <- evalToplevel Head repository headRevision host
      beforeClosure <- queryClosure availabilityPolicy cache before
      afterClosure <- queryClosure availabilityPolicy cache after
      upsertComment
        target
        marker
        (render host target.baseRef (diffClosures beforeClosure afterClosure))
 where
  report :: forall e m a. (Exception e, MonadLogger m, MonadThrow m) => e -> m a
  report failure = do
    logErrorN (convert (displayException failure))
    throwM (ExitFailure 1)
