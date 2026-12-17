-- | コマンドライン引数の読み方と、書き出す先のテスト。
module Spec.CliSpec (tests) where

import GpgEarendel.Cli (Operation (..), parserInfo)
import GpgEarendel.Json (jsonPath)
import Himari
import Options.Applicative (defaultPrefs, execParserPure, getParseResult)
import Test.Sandwich

parsed :: [String] -> Maybe Operation
parsed = getParseResult . execParserPure defaultPrefs parserInfo

tests :: TopSpec
tests = do
  describe "parserInfo" do
    it "jsonはファイルを1つ受け取る" do
      parsed ["json", "key/ncaq-public-key.asc"] `shouldBe` Just (Json [] "key/ncaq-public-key.asc")
    it "jsonは検証のためのファイルを順に受け取る" do
      parsed ["json", "--verify-with", "a.asc", "key/foo.asc", "--verify-with", "b.asc"]
        `shouldBe` Just (Json ["a.asc", "b.asc"] "key/foo.asc")
    for_ [[], ["json"], ["json", "a.asc", "b.asc"], ["generate"]] \argv ->
      it ("引数が" <> show argv <> "なら受け付けない") do
        parsed argv `shouldBe` Nothing
  describe "jsonPath" do
    for_
      [ ("key/ncaq-public-key.asc", Just "key/ncaq-public-key.json")
      , ("key/ncaq-public-key.gpg", Just "key/ncaq-public-key.json")
      , ("public-key", Just "public-key.json")
      , ("key/ncaq-public-key.json", Nothing)
      ]
      \(path, expected) ->
        it (show path <> " -> " <> show expected) do
          jsonPath path `shouldBe` expected
