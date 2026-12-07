-- | storeパスとして読めなかった時の失敗の型。
--
-- `NvdPrDiff.Failure`の失敗はstoreパスを持つので、
-- そこへ置くと`NvdPrDiff.StorePath`と循環する。
module NvdPrDiff.StorePathFailure
  ( StorePathFailure (..)
  ) where

import Himari

-- | storeパスの形をしていない。その生の値。
newtype StorePathFailure = InvalidStorePath Text
  deriving stock (Eq, Show)

instance Exception StorePathFailure where
  displayException (InvalidStorePath raw) = "storeパスではありません: " <> convert raw
