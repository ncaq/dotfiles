-- | どの証明書の公開鍵をどこへ配るかを書いた`certificates.json`の読み取り。
--
-- 送り先は実行する時の引数では選ばせず、このファイルだけで決める。
-- 独立した主鍵を持つ環境の公開鍵をkeys.openpgp.orgへ送ると、
-- メールアドレスで引いた時に自分の鍵と入れ替わってしまう。
-- 引数の打ち間違いでそれが起きないように、送ってよい先を証明書ごとに先に書いておく。
--
-- 人が手で書くファイルなので、知らないキーや知らない送り先があれば読むのを止める。
module GpgEarendel.Publish.Declaration
  ( Declaration (..)
  , Declared (..)
  , Destination (..)
  , DeclarationError (..)
  , destinationName
  , readDeclaration
  ) where

import Data.ByteString qualified as B
import Data.Text qualified as T
import Himari

newtype Declaration = Declaration
  { certificates :: Map Text Declared
  -- ^ 証明書に付けた名前から、その宣言を引く。
  }
  deriving stock (Eq, Generic, Show)
  deriving (FromJSON) via CustomJSON '[RejectUnknownFields] Declaration

data Declared = Declared
  { publicKey :: FilePath
  -- ^ 公開鍵のファイル。相対パスは`certificates.json`のあるディレクトリから辿る。
  , destinations :: [Destination]
  -- ^ 公開鍵を配る先。書かれた順に配る。
  }
  deriving stock (Eq, Generic, Show)
  deriving (FromJSON) via CustomJSON '[RejectUnknownFields] Declared

-- | 公開鍵を配る先。
data Destination
  = -- | GitHubのアカウントに登録するGPG鍵。コミットの署名の検証に使われる。
    GitHub
  | Keybase
  | -- | keys.openpgp.org。メールアドレス1つにつき鍵を1つしか載せない。
    KeysOpenpgpOrg
  deriving stock (Bounded, Enum, Eq, Ord, Show)

-- | `certificates.json`に書く時の名前。
destinationName :: Destination -> Text
destinationName = \case
  GitHub -> "github"
  Keybase -> "keybase"
  KeysOpenpgpOrg -> "keys.openpgp.org"

instance FromJSON Destination where
  parseJSON = withText "Destination" \name ->
    case find (\destination -> destinationName destination == name) [minBound .. maxBound] of
      Just destination -> pure destination
      Nothing ->
        fail
          ( "知らない送り先です: "
              <> convert name
              <> "。書けるのは"
              <> convert (T.intercalate "と" (fmap destinationName [minBound .. maxBound]))
              <> "です"
          )

data DeclarationError
  = -- | ファイルを`certificates.json`として読めない。
    InvalidDeclaration FilePath String
  deriving stock (Eq, Show)

instance Exception DeclarationError where
  displayException = \case
    InvalidDeclaration path message -> path <> "を読めません: " <> message

readDeclaration :: (MonadIO m, MonadThrow m) => FilePath -> m Declaration
readDeclaration path =
  liftIO (B.readFile path)
    >>= either (throwM . InvalidDeclaration path) pure . eitherDecodeStrict
