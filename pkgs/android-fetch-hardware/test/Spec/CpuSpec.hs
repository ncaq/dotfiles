-- | cpufreqのpolicyの読み方と書き方のテスト。
module Spec.CpuSpec (tests) where

import AndroidFetchHardware.Cpu (Cluster (..), clusters, formatClusters, socName)
import AndroidFetchHardware.Parser (parsePrefix)
import Himari
import Test.Sandwich

tests :: TopSpec
tests = do
  describe "clusters" do
    it "policyごとの行を読む" do
      parsePrefix clusters "3532800 0 1 2 3 4 5\n4473600 6 7\n"
        `shouldBe` Just [Cluster 3532800 6, Cluster 4473600 2]
    it "末尾の改行が無くても読む" do
      parsePrefix clusters "3532800 0 1 2 3 4 5\n4473600 6 7"
        `shouldBe` Just [Cluster 3532800 6, Cluster 4473600 2]
    it "途中に読めない行があれば全体を読まない" do
      parsePrefix clusters "3532800 0 1 2 3 4 5\ncat: permission denied\n4473600 6 7\n"
        `shouldBe` Nothing
    it "コア番号の無い行は読まない" do
      parsePrefix clusters "3532800\n" `shouldBe` Nothing
  describe "formatClusters" do
    it "速いコアから並べて合計のコア数を前に書く" do
      formatClusters [Cluster 3532800 6, Cluster 4473600 2]
        `shouldBe` "(8) 2x 4.47 GHz + 6x 3.53 GHz"
    it "3つのまとまりも速い順に並べる" do
      formatClusters [Cluster 2700000 4, Cluster 4210000 1, Cluster 3500000 3]
        `shouldBe` "(8) 1x 4.21 GHz + 3x 3.50 GHz + 4x 2.70 GHz"
  describe "socName" do
    it "派生の符号まで含めた型番で引く" do
      socName "SM8750-AC" `shouldBe` Just "Qualcomm Snapdragon 8 Elite for Galaxy"
    it "派生の符号が無い型番とは区別する" do
      socName "SM8750" `shouldBe` Nothing
