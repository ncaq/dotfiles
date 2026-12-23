-- | gpgの出力を読むパーサの共通部分。
--
-- 欄の値も、欄の中の区切りやエスケープも、megaparsecのパーサで文法として書く。
-- 想定と違う入力を、黙って読み違えずに、どこで何を期待していたかの付いた失敗にするためである。
module GpgEarendel.Parser
  ( Parser
  , Bundle
  , Failure (..)
  , parseText
  , hexDigit
  , hexByte
  , hexText
  , escapedText
  ) where

import Data.ByteString.Builder qualified as BB
import Data.ByteString.Lazy qualified as BL
import Data.Char (isHexDigit)
import Data.Text.Encoding qualified as TE
import Himari hiding (try, (<?>))
import Text.Megaparsec hiding (many, some, try)
import Text.Megaparsec.Char

type Parser = Parsec Failure Text

type Bundle = ParseErrorBundle Text Failure

-- | 文法では表せない失敗。
newtype Failure
  = InvalidUtf8 ByteString
  deriving stock (Eq, Ord, Show)

instance ShowErrorComponent Failure where
  showErrorComponent = \case
    InvalidUtf8 bytes -> "エスケープを戻すとUTF-8として読めません: " <> show bytes

-- | 文字列の全体をパーサで読む。
--
-- 読み残しは想定外の入力として失敗にする。
parseText :: (Exception e, MonadThrow m) => (Bundle -> e) -> Parser a -> Text -> m a
parseText wrap parser text = either (throwM . wrap) pure (runParser (parser <* eof) "" text)

hexDigit :: (Num a) => Parser a
hexDigit = token (fmap fromIntegral . digitToIntMay) mempty <?> "16進数の数字"

hexByte :: (Num a) => Parser a
hexByte = (\high low -> high * 16 + low) <$> hexDigit <*> hexDigit

hexText :: Parser Text
hexText = takeWhile1P (Just "16進数の数字") isHexDigit

-- | ユーザIDや失効の理由の説明文のような、自由な文字列の欄のエスケープを戻す。
--
-- gpgは欄の区切りのコロンを`\x3a`に、バックスラッシュを`\x5c`に、改行を`\n`にする。
-- バイト単位でエスケープするので、戻してからUTF-8として読む。
-- 制御文字に使う`\n`のような書き方は、gpgの`es_write_sanitized`が出すものに合わせている。
escapedText :: Parser Text
escapedText = do
  start <- getOffset
  bytes <- BL.toStrict . BB.toLazyByteString . mconcat <$> many (plain <|> escape)
  case TE.decodeUtf8' bytes of
    Right text -> pure text
    Left _ -> setOffset start *> customFailure (InvalidUtf8 bytes)
 where
  plain = BB.byteString . TE.encodeUtf8 <$> takeWhile1P (Just "文字") (/= '\\')
  escape = char '\\' *> (BB.word8 <$> (char 'x' *> hexByte <|> control))
  control =
    choice
      [ 10 <$ char 'n'
      , 13 <$ char 'r'
      , 12 <$ char 'f'
      , 11 <$ char 'v'
      , 8 <$ char 'b'
      , 0 <$ char '0'
      , 92 <$ char '\\'
      ]
      <?> "エスケープの文字"
