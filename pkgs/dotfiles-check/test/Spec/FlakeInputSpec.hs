-- | flakeのinputのソースのstoreパスの取り出しのテスト。
module Spec.FlakeInputSpec (tests) where

import DotfilesCheck.FlakeInput (inputPaths)
import Himari
import Test.Sandwich

-- | `nix flake archive --json`の形の出力。
--
-- `b`と`c`はどちらも同じ`d`をinputに持つ。
archiveOutput :: Value
archiveOutput =
  [aesonQQ|{
    "inputs": {
      "a": {"inputs": {}, "path": "/nix/store/11111111111111111111111111111111-source"},
      "b": {
        "inputs": {
          "d": {"inputs": {}, "path": "/nix/store/44444444444444444444444444444444-source"}
        },
        "path": "/nix/store/22222222222222222222222222222222-source"
      },
      "c": {
        "inputs": {
          "d": {"inputs": {}, "path": "/nix/store/44444444444444444444444444444444-source"}
        },
        "path": "/nix/store/33333333333333333333333333333333-source"
      }
    },
    "path": "/nix/store/00000000000000000000000000000000-source"
  }|]

tests :: TopSpec
tests = do
  describe "inputPaths" do
    it "入れ子のinputまで、重複を除いて取り出し、flake自身は含めない" do
      inputPaths archiveOutput
        `shouldBe` Right
          [ "/nix/store/11111111111111111111111111111111-source"
          , "/nix/store/22222222222222222222222222222222-source"
          , "/nix/store/44444444444444444444444444444444-source"
          , "/nix/store/33333333333333333333333333333333-source"
          ]
    it "pathの無い相対パスのinputは飛ばして、その下のinputは取り出す" do
      inputPaths
        [aesonQQ|{
          "inputs": {
            "sub": {
              "inputs": {
                "e": {"inputs": {}, "path": "/nix/store/55555555555555555555555555555555-source"}
              }
            }
          },
          "path": "/nix/store/00000000000000000000000000000000-source"
        }|]
        `shouldBe` Right ["/nix/store/55555555555555555555555555555555-source"]
    it "inputが無ければ何も取り出さない" do
      inputPaths [aesonQQ|{"path": "/nix/store/00000000000000000000000000000000-source"}|]
        `shouldBe` Right []
    it "形の違うJSONは失敗にする" do
      isLeft (inputPaths [aesonQQ|{"inputs": {"a": {"inputs": 1}}}|]) `shouldBe` True
