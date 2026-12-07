-- | バージョンの文字列の順序。
--
-- nvdの`Version`と`VersionChunk`と同じ比べ方をする。
--
-- 文字列を数字の並びと文字の並びに区切り、それ以外の文字は区切りとして捨てる。
-- そのため`1.0`と`1-0`は同じバージョンになる。
-- 区切った塊の並びを先頭から比べて、片方がもう片方の先頭部分なら短い方が小さい。
--
-- 塊同士の比べ方は`nix-env --upgrade`と同じだが、
-- 片方がもう片方の先頭部分である時の扱いが違う。
-- `nix-env`は足りない塊を空文字列として比べるので`2.3pre1`は`2.3`より小さいが、
-- nvdは短い方を小さいとするので`2.3pre1`の方が大きい。
-- 手元で`nvd diff`した時と同じ表示になるように、nvdに合わせている。
module NvdPrDiff.VersionChunk
  ( VersionChunk (..)
  , versionChunks
  ) where

import Data.Char (isAlpha, isDigit, ord)
import Data.Text qualified as T
import Himari

-- | バージョンを区切った1つ分。
data VersionChunk
  = -- | 数字の並び。数として比べる。
    Digits Integer
  | -- | 文字の並び。
    Letters Text
  deriving stock (Eq, Show)

-- | `pre`は何よりも小さく、文字の並びは数より小さい。
-- 数同士は数として、文字の並び同士は文字コードの順に比べる。
instance Ord VersionChunk where
  compare (Digits x) (Digits y) = compare x y
  compare (Letters "pre") (Letters "pre") = EQ
  compare (Letters "pre") _ = LT
  compare _ (Letters "pre") = GT
  compare (Digits _) (Letters _) = GT
  compare (Letters _) (Digits _) = LT
  compare (Letters x) (Letters y) = compare x y

-- | バージョンの文字列を、比べるための塊の並びにする。
versionChunks :: Text -> [VersionChunk]
versionChunks text = case T.uncons text of
  Nothing -> []
  Just (first, _)
    | isDigit first ->
        let (run, rest) = T.span isDigit text
         in Digits (T.foldl' (\n digit -> n * 10 + toInteger (ord digit - ord '0')) 0 run)
              : versionChunks rest
    | isAlpha first ->
        let (run, rest) = T.span isAlpha text
         in Letters run : versionChunks rest
    | otherwise -> versionChunks (T.dropWhile (\c -> not (isDigit c || isAlpha c)) text)
