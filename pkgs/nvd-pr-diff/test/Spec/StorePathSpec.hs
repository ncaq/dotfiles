-- | storeパスの検証と、名前の取り出しのテスト。
module Spec.StorePathSpec (tests) where

import Himari
import NvdPrDiff.StorePath
import NvdPrDiff.StorePathFailure (StorePathFailure (..))
import Test.Sandwich

tests :: TopSpec
tests = do
  describe "parseStorePath" do
    it "storeパスを受け付けて、元の文字列を保つ" do
      parsed <- parseStorePath "/nix/store/0xv35fl53r5j8l99wcxqy417bx98ldn1-pcre2-10.49"
      storePathText parsed `shouldBe` "/nix/store/0xv35fl53r5j8l99wcxqy417bx98ldn1-pcre2-10.49"
    for_
      [ ("storeの外のパス", "/usr/bin/env")
      , ("名前の無いもの", "/nix/store/0xv35fl53r5j8l99wcxqy417bx98ldn1")
      , ("名前が空のもの", "/nix/store/0xv35fl53r5j8l99wcxqy417bx98ldn1-")
      , ("ハッシュが空のもの", "/nix/store/-pcre2-10.49")
      , ("ハッシュに使えない文字があるもの", "/nix/store/0XV35-pcre2-10.49")
      , ("出力の中のファイル", "/nix/store/0xv35fl53r5j8l99wcxqy417bx98ldn1-pcre2-10.49/lib")
      , ("空文字列", "")
      ]
      \(name, raw) ->
        it (name <> "を拒否する") do
          try (parseStorePath raw) >>= (`shouldBe` Left (InvalidStorePath raw))
  describe "storePathName" do
    it "ハッシュより後ろを、途中の`-`も含めて返す" do
      parsed <- parseStorePath "/nix/store/2ifqxac9bqngg0i6xvg5cd6817imi0q5-util-linux-2.42.4-bin"
      storePathName parsed `shouldBe` "util-linux-2.42.4-bin"
