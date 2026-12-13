-- | `df -k`の読み方と書き方のテスト。
module Spec.DiskSpec (tests) where

import AndroidFetchHardware.Disk (Usage (..), dfRow, formatUsage)
import AndroidFetchHardware.Parser (parsePrefix)
import Himari
import Test.Sandwich

tests :: TopSpec
tests = do
  describe "dfRow" do
    it "見出しの次の行から全体と使用量を読む" do
      parsePrefix
        dfRow
        ( "Filesystem     1K-blocks      Used Available Use% Mounted on\n"
            <> "/dev/block/dm-51 981680128 202867712 778681344  21% /data\n"
        )
        `shouldBe` Just (Usage 981680128 202867712)
    it "見出しだけでは読まない" do
      parsePrefix dfRow "Filesystem     1K-blocks      Used Available Use% Mounted on\n"
        `shouldBe` Nothing
  describe "formatUsage" do
    it "使用量と全体と割合とファイルシステムを書く" do
      formatUsage (Usage 981680128 202867712) "f2fs"
        `shouldBe` "193.47 GiB / 936.20 GiB (21%) - f2fs"
