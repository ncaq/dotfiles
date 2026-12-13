-- | OSのバージョンの読み方。
module AndroidFetchHardware.Os
  ( oneUiVersion
  ) where

import AndroidFetchHardware.Parser (Parser)
import Data.Text qualified as T
import Himari
import Text.Megaparsec.Char.Lexer qualified as L

-- | `ro.build.version.oneui`の`90000`を`9.0`、`60101`を`6.1`と読む。
oneUiVersion :: Parser Text
oneUiVersion = format <$> L.decimal
 where
  format :: Int -> Text
  format number = T.show (number `div` 10000) <> "." <> T.show (number `div` 100 `mod` 100)
