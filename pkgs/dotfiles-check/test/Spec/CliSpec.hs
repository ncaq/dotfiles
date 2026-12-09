-- | コマンドライン引数の解釈のテスト。
module Spec.CliSpec (tests) where

import DotfilesCheck.Cli (Options (..), optionsArguments, parserInfo)
import DotfilesCheck.Output (Output (..))
import Himari
import Options.Applicative (defaultPrefs, execParserPure, getParseResult)
import Test.Sandwich hiding (Options)

parse :: [String] -> Maybe Options
parse = getParseResult . execParserPure defaultPrefs parserInfo

tests :: TopSpec
tests = do
  describe "parserInfo" do
    it "引数が無ければ手元向けの軽いchecksを選ぶ" do
      parse [] `shouldBe` Just (Options [Checks] False [])
    it "出力を加えた時は、加えたものだけを処理する" do
      parse ["--ci-jobs"] `shouldBe` Just (Options [CiJobs] False [])
      parse ["--nix-on-droid-jobs"] `shouldBe` Just (Options [NixOnDroidJobs] False [])
    it "複数の出力を加えられて、順番は定義の順にする" do
      parse ["--nix-on-droid-jobs", "--ci-jobs", "--checks"]
        `shouldBe` Just (Options [Checks, CiJobs, NixOnDroidJobs] False [])
    it "同じ出力を重ねて加えても1回だけ処理する" do
      parse ["--ci-jobs", "--ci-jobs"] `shouldBe` Just (Options [CiJobs] False [])
    it "--push-publicは出力の選び方を変えずに、公開のniks3サーバへの登録だけを有効にする" do
      parse ["--push-public"] `shouldBe` Just (Options [Checks] True [])
      parse ["--push-public", "--ci-jobs"] `shouldBe` Just (Options [CiJobs] True [])
      parse ["--ci-jobs", "--push-public"] `shouldBe` Just (Options [CiJobs] True [])
    it "--より後ろの引数はnix-fast-buildへ渡すものとして受け取る" do
      parse ["--ci-jobs", "--", "--no-nom", "--debug"]
        `shouldBe` Just (Options [CiJobs] False ["--no-nom", "--debug"])
      parse ["--", "--push-public"] `shouldBe` Just (Options [Checks] False ["--push-public"])
    it "--を挟まない未知のオプションは誤りにする" do
      parse ["--impure"] `shouldBe` Nothing
  describe "optionsArguments" do
    it "解釈すると元のOptionsに戻る引数にする" do
      for_
        [ Options [Checks] False []
        , Options [CiJobs] True []
        , Options [Checks, CiJobs, NixOnDroidJobs] False ["--no-nom", "--debug"]
        , Options [NixOnDroidJobs] True ["--push-public"]
        ]
        \options -> parse (convert <$> optionsArguments options) `shouldBe` Just options
    it "追加の引数が無ければ--を付けない" do
      optionsArguments (Options [CiJobs] True []) `shouldBe` ["--ci-jobs", "--push-public"]
