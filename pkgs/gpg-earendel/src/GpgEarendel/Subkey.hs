-- | 発行する副鍵の、能力とアルゴリズムと有効期限。
--
-- どれも最後は`gpg --quick-add-key`の引数になるが、文字列のまま持ち回らずに専用の型にする。
-- 引数の順序を取り違えないようにして、
-- gpgが受け付けない形を、主鍵のパスフレーズを聞く前のコマンドライン引数を読む時点で弾くためである。
module GpgEarendel.Subkey
  ( Capability (..)
  , usageArgument
  , Algorithm
  , parseAlgorithm
  , algorithmArgument
  , defaultAlgorithm
  , Expiration
  , parseExpiration
  , expirationArgument
  , defaultExpiration
  ) where

import Data.Char (isAsciiLower, isAsciiUpper, isDigit)
import GpgEarendel.Parser (Parser)
import Himari hiding (try)
import Text.Megaparsec hiding (many, some)
import Text.Megaparsec.Char

-- | 発行する副鍵に持たせる能力。
--
-- 1つの副鍵には1つの能力だけを持たせる。
-- 署名の鍵だけ、認証の鍵だけを配れるようにするためである。
-- 暗号の副鍵は送る側が宛先を選べるように全てのholderで共通にするので、ここでは発行しない。
data Capability
  = Sign
  | Authenticate
  deriving stock (Bounded, Enum, Eq, Ord, Show)

-- | `gpg --quick-add-key`に渡す用途の名前。
usageArgument :: Capability -> String
usageArgument = \case
  Sign -> "sign"
  Authenticate -> "auth"

-- | `rsa4096`や`ed25519`のような、鍵のアルゴリズムの名前。
--
-- 構築子は公開せず、`parseAlgorithm`で作る。
newtype Algorithm = Algorithm Text
  deriving stock (Eq, Ord, Show)

-- | アルゴリズムの名前を読む。
--
-- gpgが知っている名前かどうかまでは確かめず、名前として使える文字だけからなることを確かめる。
-- 知っている名前の一覧はgpgの版によって変わるためである。
-- `brainpoolP256r1`のように大文字を含む名前や、`future-default`のようにハイフンを含む名前もある。
-- ハイフンで始まるものは、gpgがオプションとして読んでしまうので断る。
parseAlgorithm :: Text -> Maybe Algorithm
parseAlgorithm = parseMaybe (Algorithm . fst <$> match name)
 where
  name :: Parser ()
  name = void (satisfy alphanumeric *> takeWhileP (Just "英数字かハイフン") continuing)
  alphanumeric c = isAsciiLower c || isAsciiUpper c || isDigit c
  continuing c = alphanumeric c || c == '-'

algorithmArgument :: Algorithm -> String
algorithmArgument (Algorithm name) = convert name

-- | 既定のアルゴリズム。理由は`key/README.md`に書いている。
defaultAlgorithm :: Algorithm
defaultAlgorithm = Algorithm "rsa4096"

-- | `2y`や`2028-12-31`のような、gpgが受け付ける形の有効期限。
--
-- 構築子は公開せず、`parseExpiration`で作る。
newtype Expiration = Expiration Text
  deriving stock (Eq, Ord, Show)

-- | 有効期限を読む。
--
-- GnuPGのマニュアルの`--quick-add-key`の節にある形だけを受け付ける。
--
-- - `0`か`never`か`none`: 期限なし
-- - 数に`d`か`w`か`m`か`y`を続けたもの: 今からの日数、週数、月数、年数。単位が無ければ日数
-- - `seconds=`に数を続けたもの: 今からの秒数
-- - `YYYY-MM-DD`: 日付
-- - `YYYYMMDDThhmmss`: UTCの日時
parseExpiration :: Text -> Maybe Expiration
parseExpiration = parseMaybe (Expiration . fst <$> match expiration)
 where
  expiration :: Parser ()
  expiration =
    choice
      [ void (string "never")
      , void (string "none")
      , string "seconds=" *> digits
      , try (fixed 8 *> char 'T' *> fixed 6)
      , try (fixed 4 *> char '-' *> fixed 2 *> char '-' *> fixed 2)
      , digits *> void (optional (oneOf ['d', 'w', 'm', 'y']))
      ]
  digits = void (takeWhile1P (Just "数字") isDigit)
  -- 決まった桁数の数字。
  fixed :: Int -> Parser ()
  fixed n = void (count n digitChar)

expirationArgument :: Expiration -> String
expirationArgument (Expiration text) = convert text

-- | 既定の有効期限。理由は`key/README.md`に書いている。
defaultExpiration :: Expiration
defaultExpiration = Expiration "2y"
