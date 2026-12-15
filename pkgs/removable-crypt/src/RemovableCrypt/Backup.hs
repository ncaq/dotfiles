-- | マウントした2つのデバイスの間で、送り元のsnapperのスナップショットを送り先へ送る。
--
-- 送り元のスナップショットは`RemovableCrypt.Mount`がマウントの時にも取っているが、
-- マウントしてから後に鍵を作り直したような変更も送れるように、
-- 送る直前にも取る。
-- 転送はsnbk(snapper-backup)のbtrfs send/receiveの増分転送に任せる。
--
-- 送り先は受け取ったスナップショットを溜めておくだけで、ライブの木としては使わない。
-- 送り元が壊れた時は、送り先のスナップショットから中身をコピーして取り出す。
module RemovableCrypt.Backup
  ( backup
  ) where

import Himari
import RemovableCrypt.BackupPair (BackupPair, backupRoot, backupSubvolume, source, target)
import RemovableCrypt.Command
  ( checkMounted
  , cleanupBackupSnapshots
  , createSnapshot
  , createSubvolume
  , scrub
  , transferSnapshots
  )
import RemovableCrypt.Failure (Failure (..))
import RemovableCrypt.MapperName (mountPoint)
import RemovableCrypt.System (System (..))

-- | スナップショットを送り、送り先の古い世代を掃除して、送り先を検証する。
--
-- 失敗したら`Failure`を投げる。
-- 途中で止まっても、送り先には中断されたスナップショットが残るだけで、
-- snbkは次の転送でそれを送り直す。
backup :: (MonadThrow m) => System m -> BackupPair -> m ()
backup system pair = do
  controllable <- system.mapperControllable
  unless controllable (throwM NoPermission)
  -- マウントされていない時に進むと、
  -- ルートのファイルシステムの上の空のマウントポイントへ書き込んでしまう。
  for_ [source pair, target pair] \name -> do
    code <- system.execute (checkMounted name)
    unless (code == ExitSuccess) (throwM (NotMounted (mountPoint name)))
  -- 初めて送る時は、送り先のサブボリュームを作る。
  -- snapperはconfigの`SUBVOLUME`と、その中の`.snapshots`の両方がサブボリュームであることを求める。
  system.makeDirectory (backupRoot pair)
  for_ [backupSubvolume pair, backupSubvolume pair </> ".snapshots"] \path -> do
    present <- system.directoryExists path
    unless present (run (createSubvolume path))
  run (createSnapshot (source pair) "backup")
  run (transferSnapshots pair)
  run (cleanupBackupSnapshots pair)
  -- 送り先は普段は使わないので、壊れていても取り出す時まで気付けない。
  -- 送るたびに確かめておく。
  run (scrub (target pair))
 where
  run command =
    system.execute command >>= \case
      ExitSuccess -> pure ()
      code -> throwM (CommandFailed command code)
