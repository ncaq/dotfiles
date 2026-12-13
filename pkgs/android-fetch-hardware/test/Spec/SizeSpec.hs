-- | 容量の書き方のテスト。
module Spec.SizeSpec (tests) where

import AndroidFetchHardware.Size (formatKib)
import Himari
import Test.Sandwich

tests :: TopSpec
tests = describe "formatKib" do
  it "GiBで書く" do
    formatKib 15453036 `shouldBe` "14.74 GiB"
  it "1024 GiB以上はTiBで書く" do
    formatKib (2 * 1024 * 1024 * 1024) `shouldBe` "2.00 TiB"
