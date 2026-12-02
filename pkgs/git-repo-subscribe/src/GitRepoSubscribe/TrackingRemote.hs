-- | チェックアウトしているブランチが追跡しているリモート。
module GitRepoSubscribe.TrackingRemote
  ( TrackingRemote (..)
  ) where

import GitRepoSubscribe.ConfiguredRemote (ConfiguredRemote)
import GitRepoSubscribe.RemoteName (RemoteName)
import Himari

-- | ブランチの追跡先として設定されているリモートの名前と、そのURL。
data TrackingRemote = TrackingRemote
  { name :: RemoteName
  , url :: ConfiguredRemote
  }
  deriving stock (Eq, Show)
