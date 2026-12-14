-- | ユーザIDの自己署名に書かれている、アルゴリズムの優先順位と機能。
module GpgEarendel.Preference
  ( Preferences (..)
  , Features (..)
  , preferencesField
  ) where

import GpgEarendel.Named
import GpgEarendel.Parser
import Himari hiding (try, (<?>))
import Text.Megaparsec hiding (many, some, try)
import Text.Megaparsec.Char
import Text.Megaparsec.Char.Lexer qualified as L

data Preferences = Preferences
  { symmetric :: [Named]
  -- ^ 優先する順に並べた共通鍵暗号。
  , hash :: [Named]
  , compression :: [Named]
  , aead :: [Named]
  , features :: Features
  , keyserverNoModify :: Bool
  -- ^ 鍵の持ち主以外がkeyserverの上の鍵を書き換えないよう求めているか。
  }
  deriving stock (Eq, Generic, Show)
  deriving (ToJSON) via CustomJSON '[] Preferences

-- | 鍵の持ち主の実装が対応している機能。
--
-- AEADへの対応は、`Preferences`の`aead`とレコードの更新が曖昧にならないように別の名前で持ち、
-- JSONでは`aead`にする。
data Features = Features
  { modificationDetection :: Bool
  -- ^ 改竄検出(MDC)。
  , aeadEncryption :: Bool
  }
  deriving stock (Eq, Generic, Show)
  deriving (ToJSON) via CustomJSON '[FieldLabelModifier '[Rename "aeadEncryption" "aead"]] Features

-- | `--edit-key`の`uid`の行の13番目の欄。
--
-- `S9 S8 H10 Z2,mdc,no-ks-modify`のように、
-- 空白で区切ったアルゴリズムの優先順位の後ろに、カンマで区切って機能が続く。
-- アルゴリズムは`S`が共通鍵暗号、`H`がハッシュ、`Z`が圧縮、`A`がAEADを表す。
-- 失効したユーザIDのように優先順位を持たないものは、アルゴリズムの部分が空になる。
--
-- 知らないものを読み飛ばすと気付かないまま情報が欠けるので、失敗にする。
preferencesField :: Parser Preferences
preferencesField = do
  algorithms <- sepEndBy algorithm (char ' ')
  flags <- many (char ',' *> flag)
  pure (foldl' (&) unspecified (algorithms <> flags))
 where
  unspecified =
    Preferences
      { symmetric = []
      , hash = []
      , compression = []
      , aead = []
      , features = Features{modificationDetection = False, aeadEncryption = False}
      , keyserverNoModify = False
      }
  algorithm :: Parser (Preferences -> Preferences)
  algorithm =
    choice
      [ (\n p -> p{symmetric = p.symmetric <> [n]}) <$> numbered 'S' symmetricAlgorithm
      , (\n p -> p{hash = p.hash <> [n]}) <$> numbered 'H' hashAlgorithm
      , (\n p -> p{compression = p.compression <> [n]}) <$> numbered 'Z' compressionAlgorithm
      , (\n p -> p{aead = p.aead <> [n]}) <$> numbered 'A' aeadAlgorithm
      ]
      <?> "アルゴリズム"
  numbered :: Char -> (Int -> Named) -> Parser Named
  numbered letter name = char letter *> (name <$> L.decimal)
  flag :: Parser (Preferences -> Preferences)
  flag =
    choice
      [ (\p -> p{features = p.features{modificationDetection = True}}) <$ string "mdc"
      , (\p -> p{features = p.features{aeadEncryption = True}}) <$ string "aead"
      , (\p -> p{keyserverNoModify = True}) <$ string "no-ks-modify"
      ]
      <?> "機能"
