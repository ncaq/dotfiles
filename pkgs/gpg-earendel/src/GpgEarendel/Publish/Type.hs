-- | 公開鍵の配布で、送り先ごとの処理が共有する型。
module GpgEarendel.Publish.Type
  ( Target (..)
  , Outcome (..)
  , Services (..)
  , defaultServices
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

-- | 送り先と話すのに使うもの。
--
-- 既定のものは`defaultServices`で、テストでは偽のものへ差し替える。
data Services = Services
  { gh :: FilePath
  -- ^ GitHub CLI。認証と権限の管理を任せる。
  , keybase :: FilePath
  , keysOpenpgpOrg :: String
  -- ^ keys.openpgp.orgのURLの、パスより前の部分。
  , keyringHome :: Maybe FilePath
  -- ^ Keybaseが公開鍵を読む鍵束。`Nothing`なら普段の鍵束。
  }
  deriving stock (Eq, Show)

defaultServices :: Services
defaultServices =
  Services
    { gh = "gh"
    , keybase = "keybase"
    , keysOpenpgpOrg = "https://keys.openpgp.org"
    , keyringHome = Nothing
    }
