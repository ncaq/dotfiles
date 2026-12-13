-- | 端末のコマンドの出力を読むパーサの共通部分。
module AndroidFetchHardware.Parser
  ( Parser
  , seek
  , parsePrefix
  ) where

import Himari hiding (try)
import Text.Megaparsec (Parsec, anySingle, parseMaybe, skipManyTill, takeRest, try)

type Parser = Parsec Void Text

-- | パーサが合う最初の場所まで読み飛ばす。
seek :: Parser a -> Parser a
seek parser = skipManyTill anySingle (try parser)

-- | 先頭からパーサで読んで、残りは捨てる。
--
-- 端末が返す出力は、読みたい値の後ろに何が続くかが端末やAndroidのバージョンで変わるので、
-- 後ろは見ない。
parsePrefix :: Parser a -> Text -> Maybe a
parsePrefix parser = parseMaybe (parser <* takeRest)
