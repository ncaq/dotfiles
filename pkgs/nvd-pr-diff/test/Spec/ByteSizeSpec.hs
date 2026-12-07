-- | バイト数の差の表示のテスト。
--
-- 期待する値は、nvdの`render_bytes`へ同じ数を渡した時の表示である。
module Spec.ByteSizeSpec (tests) where

import Himari
import NvdPrDiff.ByteSize
import Test.Sandwich

tests :: TopSpec
tests = describe "renderSigned" do
  for_
    [ (0, "+0B")
    , (1, "+1B")
    , (-512, "-512B")
    , -- 1024未満は割らずに、3桁ごとに区切る。
      (1023, "+1,023B")
    , (1024, "+1.0KiB")
    , (-1024, "-1.0KiB")
    , (1536, "+1.5KiB")
    , -- ちょうど半分の端数は偶数へ丸める。
      (1280, "+1.2KiB")
    , (1792, "+1.8KiB")
    , -- 半分を少しでも超えれば切り上げる。
      (1281, "+1.3KiB")
    , -- 丸めた結果が1024になっても単位は上げない。
      (1048575, "+1,024.0KiB")
    , (1048576, "+1.0MiB")
    , (-148792934, "-141.9MiB")
    , (80530636800, "+75.0GiB")
    , -- 最後の単位を使い切ったら、そのまま大きな数を出す。
      (1024 ^ (7 :: Int) * 3, "+3,072.0EiB")
    ]
    \(bytes, expected) ->
      it (show bytes <> "は" <> convert expected <> "になる") do
        renderSigned bytes `shouldBe` expected
