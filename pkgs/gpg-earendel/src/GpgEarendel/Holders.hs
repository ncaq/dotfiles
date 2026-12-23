-- | どの環境(holder)がどの鍵の秘密鍵を持っているかを書いた`holders.json`の読み書き。
--
-- ファイルの意味は`key/holders.nix`に書いてある。
-- 人が手でも書き換えるファイルなので、知らないキーがあれば捨てずに読むのを止める。
module GpgEarendel.Holders
  ( Holders (..)
  , Holder (..)
  , HoldersError (..)
  , readHolders
  , encodeHolders
  , holdersPath
  , keysOf
  , setKeys
  , heldFingerprints
  ) where

import Data.Aeson.Encode.Pretty (Config (..), Indent (..), defConfig)
import Data.ByteString qualified as B
import Data.ByteString.Lazy qualified as BL
import Data.Map.Strict qualified as Map
import Data.Set qualified as Set
import Himari

newtype Holders = Holders
  { holders :: Map Text Holder
  }
  deriving stock (Eq, Generic, Show)
  deriving (FromJSON, ToJSON) via CustomJSON '[RejectUnknownFields] Holders

newtype Holder = Holder
  { keys :: [Text]
  -- ^ 持っている鍵のフィンガープリント。
  }
  deriving stock (Eq, Generic, Show)
  deriving (FromJSON, ToJSON) via CustomJSON '[RejectUnknownFields] Holder

data HoldersError
  = InvalidHolders FilePath String
  deriving stock (Eq, Show)

instance Exception HoldersError where
  displayException = \case
    InvalidHolders path message -> path <> "を読めません: " <> message

holdersPath :: FilePath -> FilePath
holdersPath publicKey = takeDirectory publicKey </> "holders.json"

readHolders :: (MonadIO m, MonadThrow m) => FilePath -> m Holders
readHolders path =
  liftIO (B.readFile path)
    >>= either (throwM . InvalidHolders path) pure . eitherDecodeStrict

keysOf :: Text -> Holders -> Maybe [Text]
keysOf name file = (.keys) <$> Map.lookup name file.holders

setKeys :: Text -> [Text] -> Holders -> Holders
setKeys name keys file = Holders{holders = Map.insert name Holder{keys} file.holders}

heldFingerprints :: Holders -> Set Text
heldFingerprints file = foldMap (\holder -> Set.fromList holder.keys) file.holders

-- | 人が読んで手でも書き換えられるように、字下げして書き出す。
--
-- holderは名前の順に並べ、鍵は書かれた順のままにする。
-- 細かい整形はここでは合わせず、`nix fmt`に任せる。
-- prettierは1行に収まる配列を畳むので、書き出した直後は整形の差分が出ることがある。
encodeHolders :: Holders -> ByteString
encodeHolders =
  BL.toStrict
    . encodePretty'
      defConfig
        { confIndent = Spaces 2
        , confCompare = compare
        , confTrailingNewline = True
        }
