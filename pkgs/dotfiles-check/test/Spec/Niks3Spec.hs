-- | niks3のサーバへの登録の補助のテスト。
module Spec.Niks3Spec (tests) where

import DotfilesCheck.Niks3 (narinfoUrl)
import Himari
import Test.Sandwich

tests :: TopSpec
tests = do
  describe "narinfoUrl" do
    it "storeパスのハッシュからnarinfoのURLを作る" do
      narinfoUrl "https://cache.example.com/" "/nix/store/22222222222222222222222222222222-a"
        `shouldBe` Just "https://cache.example.com/22222222222222222222222222222222.narinfo"
    it "末尾にスラッシュの無いURLでも同じURLを作る" do
      narinfoUrl "https://cache.example.com" "/nix/store/22222222222222222222222222222222-a"
        `shouldBe` Just "https://cache.example.com/22222222222222222222222222222222.narinfo"
    it "storeパスとして読めないものは扱わない" do
      narinfoUrl "https://cache.example.com/" "/tmp/22222222222222222222222222222222-a"
        `shouldBe` Nothing
      narinfoUrl "https://cache.example.com/" "/nix/store/2222-a" `shouldBe` Nothing
      narinfoUrl "https://cache.example.com/" "/nix/store/22222222222222222222222222222222"
        `shouldBe` Nothing
