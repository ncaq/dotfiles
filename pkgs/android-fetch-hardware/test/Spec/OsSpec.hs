-- | One UIのバージョンの読み方のテスト。
module Spec.OsSpec (tests) where

import AndroidFetchHardware.Os (oneUiVersion)
import AndroidFetchHardware.Parser (parsePrefix)
import Himari
import Test.Sandwich

tests :: TopSpec
tests = describe "oneUiVersion" do
  it "メジャーとマイナーを読む" do
    parsePrefix oneUiVersion "90000" `shouldBe` Just "9.0"
  it "パッチは捨てる" do
    parsePrefix oneUiVersion "60101" `shouldBe` Just "6.1"
  it "数値でなければ読まない" do
    parsePrefix oneUiVersion "unknown" `shouldBe` Nothing
