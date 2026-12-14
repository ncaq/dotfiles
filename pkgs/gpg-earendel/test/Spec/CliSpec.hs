-- | コマンドライン引数の読み方のテスト。
module Spec.CliSpec (tests) where

import GpgEarendel.Cli (Operation (..), parserInfo)
import Himari
import Options.Applicative (defaultPrefs, execParserPure, getParseResult)
import Test.Sandwich

parsed :: [String] -> Maybe Operation
parsed = getParseResult . execParserPure defaultPrefs parserInfo

tests :: TopSpec
tests = describe "parserInfo" do
  it "引数が無ければ受け付ける" do
    parsed [] `shouldBe` Just Unimplemented
  it "知らない引数は受け付けない" do
    parsed ["generate"] `shouldBe` Nothing
