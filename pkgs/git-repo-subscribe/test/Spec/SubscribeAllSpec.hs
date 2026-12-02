-- | 全てのリポジトリを購読する処理のテスト。
--
-- 一時ディレクトリの中の実際のGitリポジトリで、
-- 失敗をリポジトリごとに留めることと、名前解決を待つ時の振る舞いを確かめる。
module Spec.SubscribeAllSpec (tests) where

import Capture (runCapturing)
import Data.ByteString qualified as B
import Data.Map.Strict qualified as Map
import Data.Text (isPrefixOf, isSuffixOf)
import Fixture
import GitRepoSubscribe.Completion (Completion (..))
import GitRepoSubscribe.Outcome (Outcome (..), SkipReason (..))
import GitRepoSubscribe.RemoteUrl (parseRemoteUrl)
import GitRepoSubscribe.Subscribe (subscribe)
import GitRepoSubscribe.SubscribeAll
import Himari
import Test.Sandwich

tests :: TopSpec
tests = describe "subscribeAll" do
  it "1つが失敗しても他を購読して、名前ごとの結果を返す" do
    withFixture \fixture -> do
      let destination = fixture.root </> "failed-subscription"
      present <- repository fixture
      missingUrl <-
        either throwM pure (parseRemoteUrl (convert ("file://" <> fixture.root </> "missing.git")))
      missing <- repositoryAt fixture{remoteUrl = missingUrl} destination
      -- 手元のリモートは名前解決を待たないので、待つ秒数を渡しても警告は出ない。
      (result, logs) <-
        runCapturing
          (subscribeAll (Just 0) (Map.fromList [("present", present), ("missing", missing)]))
      result `shouldBe` Right (Map.fromList [("present", Completed Cloned), ("missing", Failed)])
      -- `git clone`の引数は置き場所ごとに変わるので、失敗を報告した名前と操作と結果だけを見る。
      -- バックトレースのような余計な行が付いていないことも、末尾で確かめる。
      filter
        ( \line ->
            isPrefixOf "unable to subscribe to missing: git clone " line
              && isSuffixOf " failed with ExitFailure 128" line
        )
        logs
        `shouldBe` logs
      length logs `shouldBe` 1
      doesDirectoryExist (fixture.subscription </> ".git") >>= (`shouldBe` True)
      doesPathExist destination >>= (`shouldBe` False)
  it "更新しなかった理由を警告に出して、最後まで処理したものとして返す" do
    withFixture \fixture -> do
      target <- repository fixture
      subscribe target >>= (`shouldBe` Cloned)
      liftIO (B.writeFile (fixture.subscription </> "untracked") "dirty\n")
      runCapturing (subscribeAll Nothing (Map.fromList [("dirty", target)]))
        >>= ( `shouldBe`
                ( Right (Map.fromList [("dirty", Completed (Skipped LocalChanges))])
                , [convert fixture.subscription <> " has local changes; skipping update."]
                )
            )
  it "時間内に名前解決できなければ警告を出して、購読はそのまま試みる" do
    withFixture \fixture -> do
      target <- repository fixture
      subscribe target >>= (`shouldBe` Cloned)
      -- `.invalid`は名前解決できないことが決まっているドメイン。
      unresolvableUrl <-
        either throwM pure (parseRemoteUrl "https://unresolvable.invalid/repo.git")
      unresolvable <- repository fixture{remoteUrl = unresolvableUrl}
      runCapturing (subscribeAll (Just 0) (Map.fromList [("unresolvable", unresolvable)]))
        >>= ( `shouldBe`
                ( Right (Map.fromList [("unresolvable", Completed (Skipped RemoteUnavailable))])
                ,
                  [ "unable to resolve unresolvable.invalid within 0 seconds;"
                      <> " subscribing to unresolvable anyway."
                  , "unable to query the default branch of https://unresolvable.invalid/repo.git"
                      <> "; skipping update."
                  ]
                )
            )
