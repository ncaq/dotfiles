-- | マウントとアンマウントの時に、デバイス自身のsnapperのスナップショットを取るか。
--
-- どちらにするかは`module.nix`がデバイスごとに決めて渡す。
module RemovableCrypt.SnapshotPolicy
  ( SnapshotPolicy (..)
  , parseSnapshotPolicy
  ) where

import Himari

data SnapshotPolicy
  = -- | btrfsなら取る。
    TakeSnapshots
  | -- | 取らない。
    SkipSnapshots
  deriving stock (Eq, Show)

-- | `on`か`off`を読む。
parseSnapshotPolicy :: Text -> Maybe SnapshotPolicy
parseSnapshotPolicy = \case
  "on" -> Just TakeSnapshots
  "off" -> Just SkipSnapshots
  _ -> Nothing
