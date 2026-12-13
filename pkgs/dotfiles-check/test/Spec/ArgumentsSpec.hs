-- | `nix-fast-build`へ渡す引数の組み立てのテスト。
module Spec.ArgumentsSpec (tests) where

import DotfilesCheck.Arguments
import DotfilesCheck.Output (Output (..))
import DotfilesCheck.Plan (Plan (..))
import Himari
import Test.Sandwich

-- | 登録も追加の引数も無い、手元での既定の実行。
plain :: Invocation
plain =
  Invocation
    { output = Checks
    , system = "x86_64-linux"
    , plan = Plan{workers = 4, maxMemoryMib = 4096}
    , niks3 = Nothing
    , resultFile = Nothing
    , extraArguments = []
    }

tests :: TopSpec
tests = do
  describe "fastBuildArguments" do
    it "今のシステムの出力と、評価の割り振りを渡す" do
      fastBuildArguments plain
        `shouldBe` [ "--flake"
                   , ".#checks.x86_64-linux"
                   , "--eval-workers"
                   , "4"
                   , "--eval-max-memory-size"
                   , "4096"
                   , "--skip-cached"
                   ]
    it "指定された出力を評価する" do
      fastBuildArguments plain{output = CiJobs, system = "aarch64-linux"}
        `shouldContain` ["--flake", ".#ciJobs.aarch64-linux"]
    it "Nix-on-Droidの出力には、評価に必ず要る--impureを足す" do
      fastBuildArguments plain{output = NixOnDroidJobs, system = "aarch64-linux"}
        `shouldBe` [ "--flake"
                   , ".#nixOnDroidJobs.aarch64-linux"
                   , "--eval-workers"
                   , "4"
                   , "--eval-max-memory-size"
                   , "4096"
                   , "--skip-cached"
                   , "--impure"
                   ]
    it "登録先がある時は、途中でビルドしたものも含めて登録させる" do
      fastBuildArguments plain{niks3 = Just "https://niks3.example.com/"}
        `shouldBe` ( fastBuildArguments plain
                       <> ["--niks3-server", "https://niks3.example.com/", "--push-build-closure"]
                   )
    it "結果のファイルがある時は、結果を書き出させる" do
      fastBuildArguments plain{resultFile = Just "/tmp/result.json"}
        `shouldBe` (fastBuildArguments plain <> ["--result-file", "/tmp/result.json"])
    it "追加の引数は最後にそのまま渡す" do
      fastBuildArguments
        plain{niks3 = Just "https://niks3.example.com/", extraArguments = ["--no-nom"]}
        `shouldBe` ( fastBuildArguments plain{niks3 = Just "https://niks3.example.com/"}
                       <> ["--no-nom"]
                   )
  describe "niks3Server" do
    it "宛先とトークンのファイルの両方がある時だけ登録先にする" do
      niks3Server (Just "https://niks3.example.com/") (Just "/run/token")
        `shouldBe` Just "https://niks3.example.com/"
    it "トークンのファイルが無ければ登録しない" do
      niks3Server (Just "https://niks3.example.com/") Nothing `shouldBe` Nothing
    it "宛先が無ければ登録しない" do
      niks3Server Nothing (Just "/run/token") `shouldBe` Nothing
    it "空の値は無いものとして扱う" do
      niks3Server (Just "") (Just "/run/token") `shouldBe` Nothing
      niks3Server (Just "https://niks3.example.com/") (Just "") `shouldBe` Nothing
  describe "evaluatesOnly" do
    it "--dry-runがあれば評価だけになる" do
      evaluatesOnly ["--no-nom", "--dry-run"] `shouldBe` True
    it "--dry-runが無ければビルドもする" do
      evaluatesOnly [] `shouldBe` False
      evaluatesOnly ["--no-nom"] `shouldBe` False
