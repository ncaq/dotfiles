-- | gpgの`--with-colons`の出力を、行と欄に分ける。
--
-- 形式はGnuPGの`doc/DETAILS`に書かれている。
-- 欄の番号は`doc/DETAILS`に合わせて1から数え、1番目の欄を行の種類として分けて持つ。
module GpgEarendel.Colon
  ( Record (..)
  , ColonError (..)
  , parseRecords
  , field
  , parseField
  ) where

import Data.Char (isAlphaNum, isAscii)
import GpgEarendel.Parser
import Himari hiding (try)
import Text.Megaparsec hiding (many, some, try)
import Text.Megaparsec.Char

-- | 出力の1行。
data Record = Record
  { kind :: Text
  -- ^ 1番目の欄の、`pub`や`sig`のような行の種類。
  , fields :: [Text]
  -- ^ 2番目以降の欄。
  }
  deriving stock (Eq, Show)

data ColonError
  = -- | 出力を行と欄に分けられない。
    InvalidOutput Bundle
  | -- | 欄を解釈できない。
    InvalidField Int Record Bundle
  deriving stock (Eq, Show)

instance Exception ColonError where
  displayException = \case
    InvalidOutput bundle -> "gpgの出力を行と欄に分けられません:\n" <> errorBundlePretty bundle
    InvalidField n record bundle ->
      show n <> "番目の欄を解釈できません: " <> show record <> "\n" <> errorBundlePretty bundle

-- | 出力を行ごとに分ける。
--
-- `--edit-key`の出力の先頭に混ざる空行は読み飛ばす。
-- 最後の行の改行は無くても読む。
parseRecords :: (MonadThrow m) => Text -> m [Record]
parseRecords = parseText InvalidOutput (catMaybes <$> many line)
 where
  line = (Nothing <$ eol) <|> (Just <$> record <* (void eol <|> eof))
  record = Record <$> kind <*> many (char ':' *> value)
  kind = takeWhile1P (Just "行の種類") (\c -> isAscii c && isAlphaNum c)
  value = takeWhileP (Just "欄の値") (`notElem` [':', '\n', '\r'])

-- | n番目の欄。
--
-- 行の末尾の空の欄は省かれることがあるので、無い欄は空文字列にする。
field :: Int -> Record -> Text
field n record
  | n == 1 = record.kind
  | otherwise = fromMaybe "" (record.fields ^? ix (n - 2))

-- | n番目の欄の全体をパーサで読む。
parseField :: (MonadThrow m) => Parser a -> Int -> Record -> m a
parseField parser n record = parseText (InvalidField n record) parser (field n record)
