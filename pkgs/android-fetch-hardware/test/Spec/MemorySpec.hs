-- | `/proc/meminfo`の読み方と公称値の求め方のテスト。
module Spec.MemorySpec (tests) where

import AndroidFetchHardware.Memory (Meminfo (..), meminfo, nominalMemoryGb)
import AndroidFetchHardware.Parser (parsePrefix)
import AndroidFetchHardware.Size (formatKib)
import Himari
import Test.Sandwich

tests :: TopSpec
tests = do
  describe "meminfo" do
    it "MemTotalとSwapTotalを読む" do
      parsePrefix
        meminfo
        ( "MemTotal:       15453036 kB\n"
            <> "MemFree:          392116 kB\n"
            <> "SwapCached:        12345 kB\n"
            <> "SwapTotal:      20971516 kB\n"
            <> "SwapFree:        1234567 kB\n"
        )
        `shouldBe` Just (Meminfo 15453036 20971516)
    it "SwapTotalが無ければ読まない" do
      parsePrefix meminfo "MemTotal:       15453036 kB\n" `shouldBe` Nothing
  describe "nominalMemoryGb" do
    it "予約の分だけ小さく見える量を公称値へ切り上げる" do
      nominalMemoryGb 15453036 `shouldBe` Just 16
    it "ちょうど16 GiBは16 GBのままにする" do
      nominalMemoryGb (16 * 1024 * 1024) `shouldBe` Just 16
    it "16 GBを10進で超えて見えても1つ上の容量にはしない" do
      nominalMemoryGb 16000000 `shouldBe` Just 16
    it "知っている最大の容量を超えたら求めない" do
      nominalMemoryGb (65 * 1024 * 1024) `shouldBe` Nothing
  describe "formatKib" do
    it "GiBで書く" do
      formatKib 15453036 `shouldBe` "14.74 GiB"
    it "1024 GiB以上はTiBで書く" do
      formatKib (2 * 1024 * 1024 * 1024) `shouldBe` "2.00 TiB"
