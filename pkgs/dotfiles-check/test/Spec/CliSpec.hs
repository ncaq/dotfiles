-- | コマンドライン引数の解釈のテスト。
module Spec.CliSpec (tests) where

import DotfilesCheck.Cli (Options (..), parserInfo)
import DotfilesCheck.Output (Output (..))
import Himari
import Options.Applicative (defaultPrefs, execParserPure, getParseResult)
import Test.Sandwich hiding (Options)

parse :: [String] -> Maybe Options
parse = getParseResult . execParserPure defaultPrefs parserInfo

tests :: TopSpec
tests = describe "parserInfo" do
  it "引数が無ければ手元向けの軽いchecksを選ぶ" do
    parse [] `shouldBe` Just (Options [Checks] [])
  it "出力を加えた時は、加えたものだけを処理する" do
    parse ["--ci-jobs"] `shouldBe` Just (Options [CiJobs] [])
    parse ["--nix-on-droid-jobs"] `shouldBe` Just (Options [NixOnDroidJobs] [])
  it "複数の出力を加えられて、順番は定義の順にする" do
    parse ["--nix-on-droid-jobs", "--ci-jobs", "--checks"]
      `shouldBe` Just (Options [Checks, CiJobs, NixOnDroidJobs] [])
  it "同じ出力を重ねて加えても1回だけ処理する" do
    parse ["--ci-jobs", "--ci-jobs"] `shouldBe` Just (Options [CiJobs] [])
  it "--より後ろの引数はnix-fast-buildへ渡すものとして受け取る" do
    parse ["--ci-jobs", "--", "--no-nom", "--debug"]
      `shouldBe` Just (Options [CiJobs] ["--no-nom", "--debug"])
  it "--を挟まない未知のオプションは誤りにする" do
    parse ["--impure"] `shouldBe` Nothing
