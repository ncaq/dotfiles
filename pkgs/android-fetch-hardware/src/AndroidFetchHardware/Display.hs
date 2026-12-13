-- | ディスプレイの解像度と大きさとリフレッシュレート。
module AndroidFetchHardware.Display
  ( Display (..)
  , displayRow
  , formatDisplay
  ) where

import AndroidFetchHardware.Parser (Parser, seek)
import Data.Foldable1 qualified as F1
import Data.List.NonEmpty (NonEmpty (..))
import Data.Text qualified as T
import Himari
import Text.Megaparsec (takeWhileP)
import Text.Megaparsec.Char (char, string)
import Text.Megaparsec.Char.Lexer qualified as L
import Text.Printf (printf)

data Display = Display
  { width :: Int
  , height :: Int
  , refreshRates :: NonEmpty Double
  , xdpi :: Double
  , ydpi :: Double
  }
  deriving (Eq, Show)

-- | `dumpsys display`の`DisplayDeviceInfo{...}`の行から、解像度とリフレッシュレートと画素密度を読む。
displayRow :: Parser Display
displayRow =
  Display
    <$> (seek (string "uniqueId=\"" *> takeWhileP Nothing (/= '"') *> string "\", ") *> L.decimal)
    <*> (string " x " *> L.decimal)
    <*> seek (string "supportedRefreshRates [" *> rates <* char ']')
    <*> seek (string "density " *> (L.decimal :: Parser Int) *> string ", " *> L.float)
    <*> (string " x " *> L.float <* string " dpi")
 where
  rates = (:|) <$> L.float <*> many (string ", " *> L.float)

-- | `1968x2184 in 8.0", 120 Hz`のように書く。
--
-- 対角のインチ数は端末が直接は教えてくれないので、解像度と画素密度から求める。
-- リフレッシュレートは対応している中で最も高いものを書く。
formatDisplay :: Display -> Text
formatDisplay display =
  T.pack
    ( printf
        "%dx%d in %.1f\", %.0f Hz"
        display.width
        display.height
        ( sqrt
            ( (fromIntegral display.width / display.xdpi) ^ (2 :: Int)
                + (fromIntegral display.height / display.ydpi) ^ (2 :: Int)
            )
        )
        (F1.maximum display.refreshRates)
    )
