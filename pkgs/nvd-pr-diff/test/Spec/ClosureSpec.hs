-- | クロージャの組み立てと、そこから読み取る値のテスト。
module Spec.ClosureSpec (tests) where

import Fixture (closure, path, system)
import Himari
import NvdPrDiff.Closure
import NvdPrDiff.Failure (CacheFailure (..))
import Test.Sandwich

tests :: TopSpec
tests = do
  describe "closureOf" do
    it "根の情報が無ければ、その根を報告する" do
      root <- path "a-top-1"
      try (closure "a-top-1" [("b-foo-1.0", 1, [])]) >>= (`shouldBe` Left (ClosureRootMissing root))
  describe "closurePaths" do
    it "根自身を含む全てのパスを返す" do
      expected <- traverse path ["a-top-1", "b-foo-1.0"]
      actual <- closure "a-top-1" [("a-top-1", 1, ["b-foo-1.0"]), ("b-foo-1.0", 1, [])]
      closurePaths actual `shouldBe` expected
  describe "selectedPaths" do
    it "根が参照するsystem-pathの参照を返す" do
      expected <- traverse path ["b-foo-1.0", "c-bar-2.0"]
      actual <- system "a" ["b-foo-1.0", "c-bar-2.0"] ["d-baz-3.0"]
      selectedPaths actual `shouldBe` expected
    it "system-pathを参照していない根では、根の参照をそのまま返す" do
      expected <- traverse path ["b-foo-1.0"]
      actual <-
        closure
          "a-home-manager-generation"
          [ ("a-home-manager-generation", 1, ["b-foo-1.0"])
          , ("b-foo-1.0", 1, ["c-bar-2.0"])
          , ("c-bar-2.0", 1, [])
          ]
      selectedPaths actual `shouldBe` expected
    -- コンテナのトップレベルのように、根が直接は参照しないsystem-pathは見ない。
    it "根が直接参照していないsystem-pathは使わない" do
      expected <- traverse path ["b-container-1"]
      actual <-
        closure
          "a-top-1"
          [ ("a-top-1", 1, ["b-container-1"])
          , ("b-container-1", 1, ["c-system-path"])
          , ("c-system-path", 1, ["d-foo-1.0"])
          , ("d-foo-1.0", 1, [])
          ]
      selectedPaths actual `shouldBe` expected
  describe "diskUsage" do
    it "全てのパスの大きさを足す" do
      actual <- closure "a-top-1" [("a-top-1", 100, ["b-foo-1.0"]), ("b-foo-1.0", 250, [])]
      diskUsage actual `shouldBe` 350
