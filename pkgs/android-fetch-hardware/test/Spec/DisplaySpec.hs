-- | `dumpsys display`の読み方と書き方のテスト。
module Spec.DisplaySpec (tests) where

import AndroidFetchHardware.Display (Display (..), displayRow, formatDisplay)
import AndroidFetchHardware.Parser (parsePrefix)
import Data.List.NonEmpty (NonEmpty (..))
import Himari
import Test.Sandwich

-- | `DisplayDeviceInfo{...}`の行の、読む所の前後を残して縮めたもの。
row :: Text
row =
  "  mDisplayDeviceInfo=DisplayDeviceInfo{\"Built-in Screen\": "
    <> "uniqueId=\"local:4630946545580055170\", 1080 x 2520, modeId 1, "
    <> "renderFrameRate 120.0, defaultModeId 1, "
    <> "supportedRefreshRates [1.0, 10.0, 24.0, 30.0, 60.0, 120.0], "
    <> "density 450, 422.03 x 419.12 dpi, appVsyncOff 0, presDeadline 0}"

tests :: TopSpec
tests = do
  describe "displayRow" do
    it "解像度とリフレッシュレートと画素密度を読む" do
      parsePrefix displayRow row
        `shouldBe` Just
          ( Display
              { width = 1080
              , height = 2520
              , refreshRates = 1.0 :| [10.0, 24.0, 30.0, 60.0, 120.0]
              , xdpi = 422.03
              , ydpi = 419.12
              }
          )
    it "リフレッシュレートの無い行は読まない" do
      parsePrefix
        displayRow
        "DisplayDeviceInfo{\"Built-in Screen\": uniqueId=\"local:0\", 1080 x 2520}"
        `shouldBe` Nothing
  describe "formatDisplay" do
    it "対角のインチ数を求めて最も高いリフレッシュレートを書く" do
      formatDisplay
        ( Display
            { width = 1080
            , height = 2520
            , refreshRates = 120.0 :| [60.0, 1.0]
            , xdpi = 422.03
            , ydpi = 419.12
            }
        )
        `shouldBe` "1080x2520 in 6.5\", 120 Hz"
