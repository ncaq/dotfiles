-- | キャッシュ済みとして飛ばした属性の出力の取り出しのテスト。
module Spec.CachedOutputSpec (tests) where

import DotfilesCheck.CachedOutput (cachedOutputs, narinfoUrl)
import Himari
import Test.Sandwich

-- | `nix-fast-build`の`--result-file`の形の結果。
resultFile :: LazyByteString
resultFile =
  [here|
{
  "results": [
    {
      "attr": "cached-two-outputs",
      "cacheStatus": "cached",
      "drvPath": "/nix/store/00000000000000000000000000000000-a.drv",
      "duration": 0.0,
      "error": null,
      "outputs": {
        "doc": "/nix/store/11111111111111111111111111111111-a-doc",
        "out": "/nix/store/22222222222222222222222222222222-a"
      },
      "success": true,
      "type": "EVAL"
    },
    {
      "attr": "local",
      "cacheStatus": "local",
      "duration": 0.0,
      "error": null,
      "outputs": {"out": "/nix/store/33333333333333333333333333333333-b"},
      "success": true,
      "type": "EVAL"
    },
    {
      "attr": "not-built",
      "cacheStatus": "notBuilt",
      "duration": 0.0,
      "error": null,
      "outputs": {"out": "/nix/store/44444444444444444444444444444444-c"},
      "success": true,
      "type": "EVAL"
    },
    {
      "attr": "cached-same-output",
      "cacheStatus": "cached",
      "duration": 0.0,
      "error": null,
      "outputs": {"out": "/nix/store/22222222222222222222222222222222-a"},
      "success": true,
      "type": "EVAL"
    },
    {
      "attr": "eval-error",
      "duration": 0.0,
      "error": "error: something",
      "success": false,
      "type": "EVAL"
    },
    {
      "attr": "local",
      "duration": 1.0,
      "error": null,
      "outputs": {"out": "/nix/store/33333333333333333333333333333333-b"},
      "success": true,
      "type": "NIKS3"
    }
  ]
}
|]

tests :: TopSpec
tests = do
  describe "cachedOutputs" do
    it "substituterにだけある属性の出力を、重複を除いて取り出す" do
      cachedOutputs resultFile
        `shouldBe` Right
          [ "/nix/store/11111111111111111111111111111111-a-doc"
          , "/nix/store/22222222222222222222222222222222-a"
          ]
    it "結果が無ければ何も取り出さない" do
      cachedOutputs [here|{"results": []}|] `shouldBe` Right []
    it "形の違うJSONは失敗にする" do
      isLeft (cachedOutputs [here|{"result": []}|]) `shouldBe` True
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
