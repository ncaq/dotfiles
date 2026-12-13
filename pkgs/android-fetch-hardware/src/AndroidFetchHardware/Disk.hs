-- | ストレージの使用量。
module AndroidFetchHardware.Disk
  ( Usage (..)
  , dfRow
  , formatUsage
  ) where

import AndroidFetchHardware.Parser (Parser, seek)
import AndroidFetchHardware.Size (formatKib)
import Data.Char (isSpace)
import Data.Text qualified as T
import Himari
import Text.Megaparsec (takeWhile1P)
import Text.Megaparsec.Char (eol, hspace1)
import Text.Megaparsec.Char.Lexer qualified as L
import Text.Printf (printf)

-- | どちらもKiB単位。
data Usage = Usage
  { totalKib :: Int
  , usedKib :: Int
  }
  deriving (Eq, Show)

-- | `df -k`の見出しの次の行から、全体と使用量を読む。
dfRow :: Parser Usage
dfRow =
  seek
    ( eol
        *> takeWhile1P Nothing (not . isSpace)
        *> (Usage <$> (hspace1 *> L.decimal) <*> (hspace1 *> L.decimal))
    )

-- | `193.47 GiB / 936.20 GiB (21%) - f2fs`のように書く。
formatUsage :: Usage -> Text -> Text
formatUsage usage filesystem =
  formatKib usage.usedKib
    <> " / "
    <> formatKib usage.totalKib
    <> T.pack (printf " (%.0f%%) - " percent)
    <> filesystem
 where
  percent = fromIntegral usage.usedKib / fromIntegral usage.totalKib * 100 :: Double
