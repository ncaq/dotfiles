-- | `dumpsys batterystats`のバッテリーの容量の読み方のテスト。
module Spec.BatterySpec (tests) where

import AndroidFetchHardware.Battery (batteryCapacity)
import AndroidFetchHardware.Parser (parsePrefix)
import Himari
import Test.Sandwich

tests :: TopSpec
tests = describe "batteryCapacity" do
  it "見積もりの容量を読む" do
    parsePrefix batteryCapacity "    Estimated battery capacity: 4400 mAh" `shouldBe` Just 4400
  it "見積もりの行が無ければ読まない" do
    parsePrefix batteryCapacity "    Battery capacity: 4400 mAh" `shouldBe` Nothing
