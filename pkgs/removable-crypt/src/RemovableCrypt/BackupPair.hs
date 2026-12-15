-- | スナップショットを送る元のデバイスと送り先のデバイスの組と、送り先での置き場所。
--
-- 置き場所と名前の決め方は`module.nix`でも同じ規則で組み立てている。
-- 片方を変える時はもう片方も変える。
module RemovableCrypt.BackupPair
  ( BackupPair
  , backupPair
  , source
  , target
  , backupName
  , backupSubvolume
  , backupRoot
  ) where

import Himari
import RemovableCrypt.MapperName (MapperName, mapperNameText, mountPoint)

-- | 送り元と送り先が異なることを検査した組。
data BackupPair = BackupPair MapperName MapperName
  deriving stock (Eq, Show)

-- | 送り元と送り先が同じなら`Nothing`。
backupPair :: MapperName -> MapperName -> Maybe BackupPair
backupPair sourceName targetName =
  BackupPair sourceName targetName <$ guard (sourceName /= targetName)

source :: BackupPair -> MapperName
source (BackupPair sourceName _) = sourceName

target :: BackupPair -> MapperName
target (BackupPair _ targetName) = targetName

-- | snbkのbackup configの名前と、送り先の世代を掃除するsnapperのconfigの名前。
--
-- seminarのrootをnoaへ送る設定の`noa-backup-seminar-root`に合わせて、送り先を前に置く。
backupName :: BackupPair -> Text
backupName pair = mapperNameText (target pair) <> "-backup-" <> mapperNameText (source pair)

-- | 送り先で送り元ごとの名前空間を切るディレクトリ。
backupRoot :: BackupPair -> FilePath
backupRoot pair = mountPoint (target pair) </> "backup-snapshots"

-- | 送り先の世代を掃除するsnapperのconfigの`SUBVOLUME`。
--
-- snbkが送り先に作る`<番号>/info.xml`と`<番号>/snapshot`は、
-- snapperの`.snapshots`の中身と同じ形をしている。
-- その下の`.snapshots`を送り先にすると、
-- このサブボリュームを`SUBVOLUME`とするsnapperのconfigから見えるので、
-- 送り先に残す世代をsnapperのtimeline cleanupに決めさせられる。
backupSubvolume :: BackupPair -> FilePath
backupSubvolume pair = backupRoot pair </> convert (mapperNameText (source pair))
