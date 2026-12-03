-- | コマンドライン引数からの実行と、終了の仕方のテスト。
module Spec.CliSpec (tests) where

import Capture (runCapturing)
import Data.Text (isInfixOf)
import Fixture
import GitRepoSubscribe.Cli (run)
import GitRepoSubscribe.RemoteUrl (remoteUrlText)
import Himari
import Test.Sandwich

-- | 設定ファイルの置き場所。
configPath :: Fixture -> FilePath
configPath fixture = fixture.root </> "config.json"

-- | フィクスチャのリモートを既定の置き場所へ購読する設定を書き出して、それを渡す引数を返す。
subscribeFixture :: (MonadIO m) => Fixture -> m [String]
subscribeFixture fixture = do
  writeConfig
    (configPath fixture)
    [("fixture", remoteUrlText fixture.remoteUrl, fixture.subscription)]
  pure [configPath fixture]

tests :: TopSpec
tests = describe "run" do
  it "無いリポジトリをcloneして成功で終わる" do
    withFixture \fixture -> do
      arguments <- subscribeFixture fixture
      runCapturing (run arguments) >>= (`shouldBe` (Right (), []))
      doesDirectoryExist (fixture.subscription </> ".git") >>= (`shouldBe` True)
  it "fast-forwardできない時は警告を出して成功で終わる" do
    withFixture \fixture -> do
      arguments <- subscribeFixture fixture
      (cloned, _) <- runCapturing (run arguments)
      cloned `shouldBe` Right ()
      localHead <- commitLocally fixture
      pushUpdate fixture "remote\n" "remote"
      (result, logs) <- runCapturing (run arguments)
      result `shouldBe` Right ()
      filter (isInfixOf "unable to fast-forward") logs `shouldBe` logs
      length logs `shouldBe` 1
      gitTextIn fixture.subscription ["rev-parse", "HEAD"] >>= (`shouldBe` localHead)
  it "追跡先のリモートが無い時は警告を出して成功で終わる" do
    withFixture \fixture -> do
      arguments <- subscribeFixture fixture
      (cloned, _) <- runCapturing (run arguments)
      cloned `shouldBe` Right ()
      gitIn fixture.subscription ["remote", "remove", "origin"]
      initialHead <- gitTextIn fixture.subscription ["rev-parse", "HEAD"]
      (result, logs) <- runCapturing (run arguments)
      result `shouldBe` Right ()
      filter (isInfixOf "does not track a configured remote") logs `shouldBe` logs
      length logs `shouldBe` 1
      gitTextIn fixture.subscription ["rev-parse", "HEAD"] >>= (`shouldBe` initialHead)
  it "失敗したリポジトリがあっても他を購読してから1で終わる" do
    withFixture \fixture -> do
      let destination = fixture.root </> "failed-subscription"
      writeConfig
        (configPath fixture)
        [ ("fixture", remoteUrlText fixture.remoteUrl, fixture.subscription)
        , ("missing", convert ("file://" <> fixture.root </> "missing.git"), destination)
        ]
      (result, logs) <- runCapturing (run [configPath fixture])
      result `shouldBe` Left (ExitFailure 1)
      filter (isInfixOf "unable to subscribe to missing: ") logs `shouldBe` logs
      length logs `shouldBe` 1
      doesDirectoryExist (fixture.subscription </> ".git") >>= (`shouldBe` True)
      doesPathExist destination >>= (`shouldBe` False)
  it "置き場所の重なる設定は理由を出して何も購読せずに1で終わる" do
    withFixture \fixture -> do
      let url = remoteUrlText fixture.remoteUrl
      writeConfig
        (configPath fixture)
        [ ("outer", url, fixture.subscription)
        , ("inner", url, fixture.subscription </> "inner")
        ]
      runCapturing (run [configPath fixture])
        >>= (`shouldBe` (Left (ExitFailure 1), ["worktree paths of inner and outer overlap"]))
      doesPathExist fixture.subscription >>= (`shouldBe` False)
  it "待つ秒数として読めない引数は1で終わり、何も購読しない" do
    withFixture \fixture -> do
      arguments <- subscribeFixture fixture
      -- 使い方はoptparse-applicativeが標準エラー出力へ直接出すので、こちらのログには何も出ない。
      runCapturing (run (["--resolve-timeout", "soon"] <> arguments))
        >>= (`shouldBe` (Left (ExitFailure 1), []))
      doesPathExist fixture.subscription >>= (`shouldBe` False)
