-- | 公開鍵の配布で、送り先ごとの処理が共有する型。
module GpgEarendel.Publish.Type
  ( Target (..)
  , Outcome (..)
  ) where

import Himari

-- | 配る公開鍵。
data Target = Target
  { name :: Text
  -- ^ `certificates.json`で証明書に付けた名前。
  , path :: FilePath
  -- ^ 公開鍵のファイル。
  , fingerprint :: Text
  -- ^ 主鍵のフィンガープリント。
  , keyId :: Text
  -- ^ 主鍵の鍵ID。
  }
  deriving stock (Eq, Show)

-- | 1つの証明書を1つの送り先へ配った結果。
data Outcome
  = -- | 送り先には、公開鍵のファイルにあるものが既に全てある。何も送っていない。
    AlreadyCurrent
  | Updated
  | -- | 送り先に無いものがあるが、`--dry-run`なので送っていない。
    WouldUpdate
  | -- | 失敗した。値は人に伝える文。
    Failed String
  deriving stock (Eq, Show)
