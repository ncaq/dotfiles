-- | Nixのstoreパス。
--
-- `/nix/store/<ハッシュ>-<名前>`の形だと確かめたものだけを持つ。
-- 名前を取り出す側は、形を確かめ直さずに済む。
module NvdPrDiff.StorePath
  ( StorePath
  , parseStorePath
  , storePathText
  , storePathName
  ) where

import Data.Char (isAsciiLower, isDigit)
import Data.Text qualified as T
import Himari
import NvdPrDiff.StorePathFailure (StorePathFailure (..))

newtype StorePath = StorePath Text
  deriving newtype (Eq, Ord, Show)

instance FromJSON StorePath where
  parseJSON = withText "StorePath" fromJSONText

instance FromJSONKey StorePath where
  fromJSONKey = FromJSONKeyTextParser fromJSONText

-- | aesonのパーサの中で形を確かめる。
fromJSONText :: (MonadFail m) => Text -> m StorePath
fromJSONText = either (fail . displayException) pure . parseStorePath

storeDir :: Text
storeDir = "/nix/store/"

-- | 形を確かめてstoreパスにする。
--
-- 出力の中のファイルを指すパスは受け付けない。
parseStorePath :: (MonadThrow m) => Text -> m StorePath
parseStorePath raw =
  if maybe False wellFormed (T.stripPrefix storeDir raw)
    then pure (StorePath raw)
    else throwM (InvalidStorePath raw)
 where
  wellFormed base =
    let (digest, rest) = T.break (== '-') base
        name = T.drop 1 rest
     in not (T.null digest)
          && T.all (\c -> isAsciiLower c || isDigit c) digest
          && not (T.null name)
          && not (T.any (== '/') name)

-- | `/nix/store/`から始まる全体。
storePathText :: StorePath -> Text
storePathText (StorePath raw) = raw

-- | ハッシュより後ろの名前。
storePathName :: StorePath -> Text
storePathName (StorePath raw) = T.drop 1 (T.dropWhile (/= '-') (T.drop (T.length storeDir) raw))
