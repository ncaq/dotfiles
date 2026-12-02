-- | fetchの前後でのworktreeの状態の比較のテスト。
module Spec.WorktreeSpec (tests) where

import GitRepoSubscribe.BranchName (parseBranchName)
import GitRepoSubscribe.CommitId (parseCommitId)
import GitRepoSubscribe.ConfiguredRemote (ConfiguredRemote (..))
import GitRepoSubscribe.Outcome (SkipReason (..))
import GitRepoSubscribe.RemoteName (parseRemoteName)
import GitRepoSubscribe.TrackingRemote (TrackingRemote (..))
import GitRepoSubscribe.Worktree
import Himari
import Test.Sandwich

-- | ブランチが指定のURLの`origin`を追跡していて、
-- 1つの16進の数字を繰り返したコミットIDを持つ状態。
--
-- テスト用の値なので、検証に落ちたら例外にする。
worktreeState :: (MonadThrow m) => Text -> Text -> Char -> m WorktreeState
worktreeState branch url digit =
  WorktreeState . Just
    <$> either throwM pure (parseBranchName branch)
    <*> (Just . tracking <$> either throwM pure (parseRemoteName "origin"))
    <*> (Just <$> either throwM pure (parseCommitId (convert (replicate 40 digit))))
 where
  tracking name = TrackingRemote name (ConfiguredRemote url)

-- | ローカルの変更を調べたら失敗する検査。調べずに済ませたことを確かめるのに使う。
mustNotInspect :: Either Text Bool
mustNotInspect = Left "local changes must not be inspected"

tests :: TopSpec
tests = describe "detectConcurrentChange" do
  it "追跡先のURLが変わっていたらローカルの変更を調べずに報告する" do
    initial <- worktreeState "master" "file:///initial" '0'
    current <- worktreeState "master" "file:///changed" '0'
    detectConcurrentChange initial current mustNotInspect
      `shouldBe` Right (Just TrackingRemoteChanged)
  it "追跡先が無くなっていたらローカルの変更を調べずに報告する" do
    initial <- worktreeState "master" "file:///remote" '0'
    detectConcurrentChange initial initial{remote = Nothing} mustNotInspect
      `shouldBe` Right (Just TrackingRemoteChanged)
  it "HEADが変わっていたらローカルの変更を調べずに報告する" do
    initial <- worktreeState "master" "file:///remote" '0'
    current <- worktreeState "master" "file:///remote" '1'
    detectConcurrentChange initial current mustNotInspect `shouldBe` Right (Just HeadChanged)
  -- fetchの間にコミットが無い状態へ戻された時も、失敗ではなくHEADの変化として扱う。
  it "HEADが無くなっていたらローカルの変更を調べずに報告する" do
    initial <- worktreeState "master" "file:///remote" '0'
    detectConcurrentChange initial initial{headId = Nothing} mustNotInspect
      `shouldBe` Right (Just HeadChanged)
  it "ブランチが変わっていたらローカルの変更を調べずに報告する" do
    initial <- worktreeState "master" "file:///remote" '0'
    current <- worktreeState "topic" "file:///remote" '0'
    detectConcurrentChange initial current mustNotInspect `shouldBe` Right (Just BranchChanged)
  -- 追跡先はブランチから決まるので、切り替えで両方変わった時はブランチの変化として報告する。
  it "ブランチと追跡先が両方変わっていたらブランチの変化として報告する" do
    initial <- worktreeState "master" "file:///remote" '0'
    current <- worktreeState "topic" "file:///other" '0'
    detectConcurrentChange initial current mustNotInspect `shouldBe` Right (Just BranchChanged)
  it "他が同じでローカルの変更が増えていたら報告する" do
    unchanged <- worktreeState "master" "file:///remote" '0'
    detectConcurrentChange unchanged unchanged (Identity True)
      `shouldBe` Identity (Just LocalChangesDuringFetch)
  it "何も変わっていなければ通す" do
    unchanged <- worktreeState "master" "file:///remote" '0'
    detectConcurrentChange unchanged unchanged (Identity False) `shouldBe` Identity Nothing
