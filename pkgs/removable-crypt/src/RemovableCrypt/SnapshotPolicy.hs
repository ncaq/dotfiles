-- | マウントとアンマウントの時に、デバイス自身のsnapperのスナップショットを取るか。
--
-- 他のデバイスのスナップショットを受け取るだけのデバイスは、
-- 自分の中身を持たないので取らない。
-- snapperのconfigを作らない設定の時も、取ろうとすると失敗するので取らない。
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
