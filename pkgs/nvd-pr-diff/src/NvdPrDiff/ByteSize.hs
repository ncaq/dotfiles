-- | バイト数の差の表示。
--
-- nvdの`render_bytes`と同じ形にする。
--
-- > +0B  -512B  +1,023B  +1.2KiB  -141.9MiB
--
-- 1024で割れるだけ割って単位を上げ、割った時は小数第1位まで出す。
-- 符号は必ず付け、整数部は3桁ごとに`,`で区切る。
module NvdPrDiff.ByteSize
  ( renderSigned
  ) where

import Data.Text qualified as T
import Himari

-- | 符号付きのバイト数を表示にする。
renderSigned :: Integer -> Text
renderSigned bytes = sign <> body
 where
  sign = if bytes < 0 then "-" else "+"
  size = abs bytes
  body = case scale size 1 units of
    Nothing -> grouped size <> "B"
    Just (divisor, unit) ->
      let tenths = divideHalfEven (size * 10) divisor
       in grouped (tenths `div` 10) <> "." <> convert (show (tenths `mod` 10)) <> unit

units :: [Text]
units = ["KiB", "MiB", "GiB", "TiB", "PiB", "EiB"]

-- | 1024で割れるだけ割った時の、割る数と単位。1度も割れなければ無い。
--
-- 単位を使い切ったら、1024以上でも最後の単位のままにする。
scale :: Integer -> Integer -> [Text] -> Maybe (Integer, Text)
scale size divisor = \case
  unit : rest
    | size >= divisor * 1024 ->
        Just (fromMaybe (divisor * 1024, unit) (scale size (divisor * 1024) rest))
  _ -> Nothing

-- | 割った商を整数に丸める。端数がちょうど半分の時は偶数へ丸める。
--
-- nvdはPythonの浮動小数点数の書式で丸めていて、
-- 1024の冪での割り算は誤差が出ないので、この丸め方と同じ結果になる。
divideHalfEven :: Integer -> Integer -> Integer
divideHalfEven dividend divisor = case compare (remainder * 2) divisor of
  LT -> quotient
  GT -> quotient + 1
  EQ -> if even quotient then quotient else quotient + 1
 where
  (quotient, remainder) = dividend `divMod` divisor

-- | 負でない整数を3桁ごとに`,`で区切る。
grouped :: Integer -> Text
grouped n =
  T.reverse (T.intercalate "," (T.chunksOf 3 (T.reverse (convert (show n)))))
