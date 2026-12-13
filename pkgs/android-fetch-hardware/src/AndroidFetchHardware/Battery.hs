-- | バッテリーの容量の読み方。
module AndroidFetchHardware.Battery
  ( batteryCapacity
  ) where

import AndroidFetchHardware.Parser (Parser, seek)
import Himari
import Text.Megaparsec.Char (string)
import Text.Megaparsec.Char.Lexer qualified as L

-- | `dumpsys batterystats`の`Estimated battery capacity: 4400 mAh`からmAh単位の数値を読む。
--
-- 設計容量はrootが無いと読めないので、Androidの見積もりを使う。
batteryCapacity :: Parser Int
batteryCapacity = seek (string "Estimated battery capacity: " *> L.decimal <* string " mAh")
