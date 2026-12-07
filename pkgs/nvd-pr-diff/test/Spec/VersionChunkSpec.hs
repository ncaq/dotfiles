-- | バージョンの区切り方と順序のテスト。
--
-- 順序はnvdの`Version`の比べ方に合わせている。
-- 例の多くは`nix-env --upgrade`の説明から取っていて、nvdと結果が違う組にはその旨を書いている。
module Spec.VersionChunkSpec (tests) where

import Himari
import NvdPrDiff.VersionChunk
import Test.Sandwich

tests :: TopSpec
tests = do
  describe "versionChunks" do
    it "数字の並びと文字の並びに区切り、それ以外は捨てる" do
      versionChunks "2.44-57pre_rc1"
        `shouldBe` [Digits 2, Digits 44, Digits 57, Letters "pre", Letters "rc", Digits 1]
    it "空文字列は塊を持たない" do
      versionChunks "" `shouldBe` []
    it "桁の多い数も桁あふれせずに読む" do
      versionChunks "20261102123456789012345" `shouldBe` [Digits 20261102123456789012345]
  describe "塊の並びの順序" do
    for_
      [ ("1.0", LT, "2.3")
      , ("2.1", LT, "2.3")
      , ("2.3", EQ, "2.3")
      , ("2.5", GT, "2.3.1")
      , ("2.3.1", GT, "2.3")
      , ("2.3.1", GT, "2.3a")
      , ("2.3pre3", LT, "2.3pre12")
      , ("2.3a", LT, "2.3c")
      , ("2.3pre1", LT, "2.3c")
      , ("2.3pre1", LT, "2.3q")
      , -- 数として比べるので、桁数が違っても正しく並び、先頭の0は区別しない。
        ("1.9", LT, "1.10")
      , ("1.01", EQ, "1.1")
      , -- 区切りの文字は捨てるので、違っても等しい。
        ("1.0", EQ, "1-0")
      , -- 文字の並びは数より小さい。
        ("1.rc", LT, "1.0")
      , -- 文字の並び同士は文字コードの順なので、大文字が先に来る。
        ("1.B", LT, "1.a")
      , -- `pre`は他のどの文字の並びよりも小さい。
        ("1.pre", LT, "1.a")
      , ("1.pre", EQ, "1.pre")
      , -- 片方がもう片方の先頭部分なら短い方が小さい。
        -- `nix-env`はこの組を逆に並べるが、nvdに合わせている。
        ("2.3pre1", GT, "2.3")
      , -- バージョンの無いものは何よりも小さい。
        ("", LT, "0")
      , ("", LT, "pre")
      ]
      \(former, expected, latter) ->
        it (convert former <> "と" <> convert latter <> "を比べると" <> show expected <> "になる") do
          compare (versionChunks former) (versionChunks latter) `shouldBe` expected
