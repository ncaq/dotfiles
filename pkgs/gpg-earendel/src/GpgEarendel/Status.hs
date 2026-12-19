-- | gpgが`--status-fd`へ出す、機械で読むための状態の行。
--
-- 形式はGnuPGの`doc/DETAILS`に書かれている。
-- 1行が`[GNUPG:] <キーワード> <引数>`の形で、引数は空白で区切られる。
-- 人が読むための文は訳されたり言い回しが変わったりするので、結果の判定にはこちらを使う。
module GpgEarendel.Status
  ( Status (..)
  , StatusError (..)
  , parseStatuses
  , errorCode
  , Novelty (..)
  , importNovelties
  , noveltyName
  ) where

import Data.Bits (testBit)
import Data.Char (isAsciiUpper, isDigit)
import Data.Text qualified as T
import GpgEarendel.Parser
import Himari hiding (try)
import Text.Megaparsec hiding (many, some)
import Text.Megaparsec.Char
import Text.Megaparsec.Char.Lexer (decimal)

-- | 状態の行の1つ。
data Status
  = -- | 鍵を作った。`KEY_CREATED`。値は作った鍵のフィンガープリント。
    KeyCreated Text
  | -- | 操作が失敗した。`ERROR`。値は失敗した場所と、`gpg-error`の番号。
    -- 番号の上位は失敗の出どころで、失敗の種類は`errorCode`で取り出す。
    Failed Text Int
  | -- | 証明書を取り込んだ。`IMPORT_OK`。値は何が新しかったかを表すビットの和。
    -- 0は何も変わらなかったことを表す。ビットの意味は`importNovelties`で取り出す。
    Imported Int
  | -- | ここでは使わない行。値はキーワードと引数。
    Other Text [Text]
  deriving stock (Eq, Show)

newtype StatusError
  = -- | 出力を状態の行として読めない。
    InvalidStatus Bundle
  deriving stock (Eq, Show)

instance Exception StatusError where
  displayException = \case
    InvalidStatus bundle -> "gpgの状態の行を読めません:\n" <> errorBundlePretty bundle

-- | `gpg-error`の番号から、失敗の出どころを落として、失敗の種類だけを取り出す。
--
-- 例えばパスフレーズの誤りは、どこで起きても`GPG_ERR_BAD_PASSPHRASE`の11になる。
errorCode :: Int -> Int
errorCode = (`mod` 65536)

-- | 取り込みで新しかったものの種類。
data Novelty
  = -- | 鍵束に無かった証明書。
    NewCertificate
  | NewUserIds
  | -- | 失効や他の鍵による証明も、署名として数えられる。
    NewSignatures
  | NewSubkeys
  | NewSecretKeys
  deriving stock (Bounded, Enum, Eq, Ord, Show)

-- | 人に伝える時の、新しかったものの種類の名前。
noveltyName :: Novelty -> String
noveltyName = \case
  NewCertificate -> "証明書"
  NewUserIds -> "ユーザID"
  NewSignatures -> "署名や失効"
  NewSubkeys -> "副鍵"
  NewSecretKeys -> "秘密鍵"

-- | `IMPORT_OK`の理由のビットの和から、新しかったものの種類を取り出す。
importNovelties :: Int -> [Novelty]
importNovelties reason =
  [ novelty
  | (bit', novelty) <-
      [ (0, NewCertificate)
      , (1, NewUserIds)
      , (2, NewSignatures)
      , (3, NewSubkeys)
      , (4, NewSecretKeys)
      ]
  , testBit reason bit'
  ]

-- | 状態の行だけからなる出力を読む。
--
-- 状態の行ではない行があれば失敗にする。
-- 読み飛ばすと、gpgの出力の形が変わった時に、結果を黙って読み違えるためである。
parseStatuses :: (MonadThrow m) => Text -> m [Status]
parseStatuses = parseText InvalidStatus (many (status <* (void eol <|> eof)))
 where
  -- キーワードを読んでから引数の形を決める。
  -- 知っているキーワードの引数が想定と違う時に、使わない行として読み流さないためである。
  status =
    string "[GNUPG:] " *> keyword >>= \case
      -- `KEY_CREATED <種類> <フィンガープリント> [<ハンドル>]`。
      "KEY_CREATED" -> KeyCreated <$> (blank *> word *> blank *> hexText <* ended <* rest)
      -- `ERROR <場所> <番号> [<補足>]`。
      "ERROR" -> Failed <$> (blank *> word) <*> (blank *> decimal <* ended <* rest)
      -- `IMPORT_OK <理由> [<フィンガープリント>]`。
      "IMPORT_OK" -> Imported <$> (blank *> decimal <* ended <* rest)
      name -> Other name . T.words <$> rest
  blank = char ' '
  -- 引数がそこで終わっていること。
  ended = lookAhead (void blank <|> void eol <|> eof)
  keyword = takeWhile1P (Just "キーワード") (\c -> isAsciiUpper c || isDigit c || c == '_')
  word = takeWhile1P (Just "引数") (\c -> c /= ' ' && c /= '\n' && c /= '\r')
  rest = takeWhileP (Just "引数") (\c -> c /= '\n' && c /= '\r')
