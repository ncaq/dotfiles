-- | 購読の結果から終了コードを決めるテスト。
module Spec.CompletionSpec (tests) where

import GitRepoSubscribe.Completion
import GitRepoSubscribe.Outcome (Outcome (..), SkipReason (..))
import Himari
import Test.Sandwich

tests :: TopSpec
tests = describe "completionExitCode" do
  it "全て最後まで処理したら成功にする" do
    completionExitCode [Completed Cloned, Completed Updated] `shouldBe` ExitSuccess
  it "更新を飛ばしただけなら成功にする" do
    completionExitCode [Completed (Skipped RemoteUnavailable), Completed Updated]
      `shouldBe` ExitSuccess
  it "購読が無ければ成功にする" do
    completionExitCode [] `shouldBe` ExitSuccess
  it "1つでも失敗していれば1にする" do
    completionExitCode [Completed Cloned, Failed, Completed (Skipped LocalChanges)]
      `shouldBe` ExitFailure 1
