-- | 既存のworktreeの状態の読み取りと、fetchの前後での比較。
module GitRepoSubscribe.Worktree
  ( WorktreeState (..)
  , readWorktreeState
  , detectConcurrentChange
  , hasLocalChanges
  , currentBranch
  , trackingRemote
  , optionalHeadId
  ) where

import Data.Text (stripPrefix)
import GitRepoSubscribe.BranchName (BranchName, branchNameText, parseBranchName)
import GitRepoSubscribe.CommitId (CommitId, parseCommitId)
import GitRepoSubscribe.ConfiguredRemote (ConfiguredRemote (..))
import GitRepoSubscribe.Git (ErrorOutput (..), gitOptionalText, gitText, inWorktree)
import GitRepoSubscribe.Outcome (SkipReason (..))
import GitRepoSubscribe.RemoteName (parseRemoteName, remoteNameText)
import GitRepoSubscribe.TrackingRemote (TrackingRemote (..))
import Himari

-- | fetchの前後で変わっていないことを確かめる、worktreeの状態。
data WorktreeState = WorktreeState
  { branch :: Maybe BranchName
  , remote :: Maybe TrackingRemote
  -- ^ `branch`が追跡しているリモート。
  , headId :: Maybe CommitId
  -- ^ まだコミットが無ければ`Nothing`。
  }
  deriving stock (Eq, Show)

-- | 今のworktreeの状態を読む。
readWorktreeState :: (MonadIO m, MonadThrow m) => FilePath -> m WorktreeState
readWorktreeState path = do
  branch <- currentBranch path
  WorktreeState branch . join
    <$> traverse (trackingRemote path) branch
    <*> optionalHeadId path

-- | fetchの前後の状態を比べて、間に変わったものがあればその理由を返す。
--
-- 追跡先はブランチから決まるので、ブランチから先に比べる。
-- ローカルの変更を調べるのは高くつくので、他が変わっていない時にだけ実行する。
detectConcurrentChange
  :: (Monad m) => WorktreeState -> WorktreeState -> m Bool -> m (Maybe SkipReason)
detectConcurrentChange initial current hasChanges
  | current.branch /= initial.branch = pure (Just BranchChanged)
  | current.remote /= initial.remote = pure (Just TrackingRemoteChanged)
  | current.headId /= initial.headId = pure (Just HeadChanged)
  | otherwise = bool Nothing (Just LocalChangesDuringFetch) <$> hasChanges

-- | 追跡されているファイルの変更か、未追跡のファイルがあるか。
hasLocalChanges :: (MonadIO m, MonadThrow m) => FilePath -> m Bool
hasLocalChanges path =
  (/= mempty)
    <$> gitText
      ( inWorktree
          path
          ["-c", "core.untrackedCache=true", "status", "--porcelain=v1", "--untracked-files=normal"]
      )

-- | チェックアウトしているブランチ。detachedなら`Nothing`。
currentBranch :: (MonadIO m, MonadThrow m) => FilePath -> m (Maybe BranchName)
currentBranch path =
  gitOptionalText Inherited (inWorktree path ["symbolic-ref", "--quiet", "HEAD"])
    >>= traverse (either throwM pure . parseBranchName . dropHeads)
 where
  dropHeads name = fromMaybe name (stripPrefix "refs/heads/" name)

-- | ブランチが追跡しているリモートと、そのURL。
--
-- 追跡先が無いか、設定に名前の付いたリモートでなければ`Nothing`。
-- 追跡先には手元を表す`.`やURLも書けるが、追跡refの置き場所が決まらないので扱わない。
trackingRemote
  :: (MonadIO m, MonadThrow m) => FilePath -> BranchName -> m (Maybe TrackingRemote)
trackingRemote path branch = do
  let key = "branch." <> convert (branchNameText branch) <> ".remote"
  configured <- gitOptionalText Inherited (inWorktree path ["config", "--get", key])
  join <$> for (configured >>= preview _Right . parseRemoteName) \name ->
    fmap (TrackingRemote name . ConfiguredRemote)
      <$> gitOptionalText
        Inherited
        (inWorktree path ["remote", "get-url", "--", convert (remoteNameText name)])

-- | `HEAD`のコミット。まだコミットが無ければ`Nothing`。
optionalHeadId :: (MonadIO m, MonadThrow m) => FilePath -> m (Maybe CommitId)
optionalHeadId path =
  gitOptionalText Inherited (inWorktree path ["rev-parse", "--verify", "HEAD"])
    >>= traverse (either throwM pure . parseCommitId)
