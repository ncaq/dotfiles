-- | 想定している失敗の型。
--
-- 投稿先とGitHubの失敗は、それぞれ`NvdPrDiff.Target`と`NvdPrDiff.GitHub`にある。
module NvdPrDiff.Failure
  ( EvalFailure (..)
  , CacheFailure (..)
  ) where

import Himari
import NvdPrDiff.Side (Side, describe)
import NvdPrDiff.StorePath (StorePath, storePathText)

-- | 比べるトップレベルのstoreパスを求められなかった理由。
data EvalFailure
  = -- | リポジトリのルートが分からなかった。
    RepositoryUnresolved ExitCode
  | -- | 参照をコミットに解決できなかった。その参照。
    RevisionUnresolved Text ExitCode
  | -- | `nix eval`が失敗した。どちら側か。
    EvalFailed Side ExitCode
  deriving stock (Eq, Show)

instance Exception EvalFailure where
  displayException = \case
    RepositoryUnresolved code -> "リポジトリのルートが分かりませんでした: " <> show code
    RevisionUnresolved ref code ->
      convert ref <> "をコミットに解決できませんでした: " <> show code
    EvalFailed side code -> convert (describe side) <> "の評価が失敗しました: " <> show code

-- | キャッシュからクロージャの情報を集められなかった理由。
data CacheFailure
  = -- | 待ってもキャッシュから引けなかった。引こうとしたstoreパス。
    --
    -- そのコミットのCIがまだビルド中か、失敗している。
    ClosureUnavailable StorePath ExitCode
  | -- | `nix path-info`の出力を読めなかった。aesonの説明。
    ClosureUnreadable StorePath Text
  | -- | `nix path-info`の出力に、引いたstoreパス自身が無かった。
    ClosureRootMissing StorePath
  deriving stock (Eq, Show)

instance Exception CacheFailure where
  displayException = \case
    ClosureUnavailable root code ->
      "キャッシュからクロージャを引けませんでした。"
        <> "このコミットのCIがまだビルド中か、失敗しています: "
        <> convert (storePathText root)
        <> ": "
        <> show code
    ClosureUnreadable root detail ->
      "クロージャの情報を読めませんでした: "
        <> convert (storePathText root)
        <> ": "
        <> convert detail
    ClosureRootMissing root ->
      "クロージャの情報に自身がありませんでした: " <> convert (storePathText root)
