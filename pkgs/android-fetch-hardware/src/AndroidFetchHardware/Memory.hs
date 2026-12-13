-- | メモリとスワップの容量。
module AndroidFetchHardware.Memory
  ( Meminfo (..)
  , meminfo
  , nominalMemoryGb
  ) where

import AndroidFetchHardware.Parser (Parser, seek)
import Himari
import Text.Megaparsec.Char (hspace1, string)
import Text.Megaparsec.Char.Lexer qualified as L

-- | `/proc/meminfo`のうち使うもの。どちらもKiB単位。
data Meminfo = Meminfo
  { memTotal :: Int
  , swapTotal :: Int
  }
  deriving (Eq, Show)

-- | `/proc/meminfo`の全体から読む。
meminfo :: Parser Meminfo
meminfo = Meminfo <$> field "MemTotal" <*> field "SwapTotal"
 where
  -- `MemTotal:       15453036 kB`のような行からKiB単位の数値を読む。
  field name = seek (string (name <> ":") *> hspace1 *> L.decimal <* string " kB")

-- | 搭載メモリの公称値。
-- カーネルやファームウェアが予約する分だけ`MemTotal`は小さく見えるので、
-- 製品として売られている容量のうち、見えている量を下回らない最小のものを選ぶ。
-- メモリの「16 GB」は実際には16 GiBなので、2進接頭辞で比べる。
-- 10進で比べると、予約が少なく16 GBを超えて見える端末を1つ上の容量と誤る。
nominalMemoryGb :: Int -> Maybe Int
nominalMemoryGb kib =
  find (\gb -> gb * 1024 * 1024 >= kib) [1, 2, 3, 4, 6, 8, 12, 16, 24, 32, 48, 64]
