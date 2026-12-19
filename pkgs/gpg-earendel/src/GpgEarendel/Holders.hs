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

import Data.ByteString qualified as B
import Data.ByteString.Lazy qualified as BL
import Data.Map.Strict qualified as Map
import Data.Set qualified as Set
import Data.Text qualified as T
import Data.Text.Encoding qualified as TE
import Himari

newtype Holders = Holders
  { holders :: Map Text Holder
  }
  deriving stock (Eq, Generic, Show)
  deriving (FromJSON) via CustomJSON '[RejectUnknownFields] Holders

newtype Holder = Holder
  { keys :: [Text]
  -- ^ 持っている鍵のフィンガープリント。
  }
  deriving stock (Eq, Generic, Show)
  deriving (FromJSON) via CustomJSON '[RejectUnknownFields] Holder

data HoldersError
  = -- | ファイルを`holders.json`として読めない。
    InvalidHolders FilePath String
  deriving stock (Eq, Show)

instance Exception HoldersError where
  displayException = \case
    InvalidHolders path message -> path <> "を読めません: " <> message

-- | 公開鍵のファイルと同じディレクトリにある`holders.json`のパス。
holdersPath :: FilePath -> FilePath
holdersPath publicKey = takeDirectory publicKey </> "holders.json"

readHolders :: (MonadIO m, MonadThrow m) => FilePath -> m Holders
readHolders path =
  liftIO (B.readFile path)
    >>= either (throwM . InvalidHolders path) pure . eitherDecodeStrict

-- | holderが持っている鍵のフィンガープリント。載っていないholderは`Nothing`。
keysOf :: Text -> Holders -> Maybe [Text]
keysOf name file = (.keys) <$> Map.lookup name file.holders

-- | holderが持っている鍵を置き換える。載っていないholderは足す。
setKeys :: Text -> [Text] -> Holders -> Holders
setKeys name keys file = Holders{holders = Map.insert name Holder{keys} file.holders}

-- | いずれかのholderが持っている鍵のフィンガープリント。
heldFingerprints :: Holders -> Set Text
heldFingerprints file = foldMap (\holder -> Set.fromList holder.keys) file.holders

-- | prettierが整形し直しても変わらない形で書き出す。
--
-- `nix fmt`がJSONをprettierで整形するので、違う形で書くと整形のたびに差分が出る。
-- prettierはオブジェクトをこちらが改行した通りに残すが、
-- 文字列だけの配列は1行が80桁に収まれば1行に畳み、収まらなければ要素ごとに改行する。
-- フィンガープリントが1つなら畳まれ、2つ以上なら改行されることになる。
--
-- holderは名前の順に並べ、鍵は書かれた順のままにする。
encodeHolders :: Holders -> ByteString
encodeHolders file = TE.encodeUtf8 (T.unlines (["{"] <> holdersLines <> ["}"]))
 where
  holdersLines
    | Map.null file.holders = [indent 1 <> string "holders" <> ": {}"]
    | otherwise =
        [indent 1 <> string "holders" <> ": {"]
          <> separated (fmap holderLines (Map.toAscList file.holders))
          <> [indent 1 <> "}"]
  holderLines (name, holder) =
    [indent 2 <> string name <> ": {"] <> keysLines holder.keys <> [indent 2 <> "}"]
  keysLines keys =
    let opening = indent 3 <> string "keys" <> ": ["
        oneLine = opening <> T.intercalate ", " (fmap string keys) <> "]"
     in if T.length oneLine <= printWidth
          then [oneLine]
          else [opening] <> separated [[indent 4 <> string key] | key <- keys] <> [indent 3 <> "]"]
  -- 最後以外の要素の、最後の行の末尾にカンマを付ける。
  separated :: [[Text]] -> [Text]
  separated items = case unsnoc items of
    Nothing -> []
    Just (leading, final) -> concatMap (over _last (<> ",")) leading <> final
  indent :: Int -> Text
  indent depth = T.replicate (depth * 2) " "
  string :: Text -> Text
  string = TE.decodeUtf8Lenient . BL.toStrict . encode . String
  printWidth = 80
