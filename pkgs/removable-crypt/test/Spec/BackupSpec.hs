-- | スナップショットを送る手順のテスト。
--
-- 実機で確かめるには2つのデバイスを挿してルートで動かす必要がある。
-- 手順の並びと、マウントされていない時に何も書き込まないことをここで固定する。
module Spec.BackupSpec (tests) where

import Fixture
import Himari
import RemovableCrypt.Backup (backup)
import RemovableCrypt.BackupPair (BackupPair, backupName, backupPair, backupSubvolume)
import RemovableCrypt.Command
import RemovableCrypt.Failure (Failure (..))
import Test.Sandwich

-- | `gideon`と`two-thousand`の両方がマウントされていて、まだ一度も送っていない状態。
bothMounted :: World
bothMounted = attachedBtrfs{paths = ["/mnt/gideon", "/mnt/two-thousand"]}

-- | 送り先のサブボリュームが既にある状態。
sentBefore :: World
sentBefore =
  bothMounted
    { paths =
        bothMounted.paths
          <> ["/mnt/two-thousand/backup-snapshots", subvolume, subvolume </> ".snapshots"]
    }

-- | 送り先で`gideon`のスナップショットを置くサブボリューム。
subvolume :: FilePath
subvolume = "/mnt/two-thousand/backup-snapshots/gideon"

gideonToTwoThousand :: (MonadThrow m) => m BackupPair
gideonToTwoThousand = backupPairNamed "gideon" "two-thousand"

-- | 送って、結果と、行われた操作を順に返す。
backedUp :: (MonadThrow m, MonadUnliftIO m) => World -> m (Either Failure (), [Event])
backedUp world = do
  pair <- gideonToTwoThousand
  observed world \system -> try (backup system pair)

tests :: TopSpec
tests = do
  describe "BackupPair" do
    it "送り元と送り先が同じなら組にしない" do
      name <- mapperNamed "gideon"
      backupPair name name `shouldBe` Nothing
    it "名前は送り先を前に置く" do
      pair <- gideonToTwoThousand
      backupName pair `shouldBe` "two-thousand-backup-gideon"
    it "送り先のマウントポイントの下で、送り元ごとに置き場所を分ける" do
      pair <- gideonToTwoThousand
      backupSubvolume pair `shouldBe` "/mnt/two-thousand/backup-snapshots/gideon"
  describe "backup" do
    it "初めてなら、送り先のサブボリュームを作り、今の状態を撮ってから送り、掃除して検証する" do
      pair <- gideonToTwoThousand
      source <- mapperNamed "gideon"
      target <- mapperNamed "two-thousand"
      backedUp bothMounted
        >>= ( `shouldBe`
                ( Right ()
                ,
                  [ Executed (checkMounted source)
                  , Executed (checkMounted target)
                  , MadeDirectory "/mnt/two-thousand/backup-snapshots"
                  , Executed (createSubvolume subvolume)
                  , Executed (createSubvolume (subvolume </> ".snapshots"))
                  , Executed (createSnapshot source "backup")
                  , Executed (transferSnapshots pair)
                  , Executed (cleanupBackupSnapshots pair)
                  , Executed (scrub target)
                  ]
                )
            )
    it "送り先のサブボリュームが既にあれば作らない" do
      pair <- gideonToTwoThousand
      source <- mapperNamed "gideon"
      target <- mapperNamed "two-thousand"
      (result, events) <- backedUp sentBefore
      result `shouldBe` Right ()
      drop 3 events
        `shouldBe` [ Executed (createSnapshot source "backup")
                   , Executed (transferSnapshots pair)
                   , Executed (cleanupBackupSnapshots pair)
                   , Executed (scrub target)
                   ]
    it "権限が無ければ何もしない" do
      backedUp bothMounted{controllable = False} >>= (`shouldBe` (Left NoPermission, []))
    it "送り先がマウントされていなければ、何も書き込まない" do
      source <- mapperNamed "gideon"
      target <- mapperNamed "two-thousand"
      backedUp bothMounted{failing = (== checkMounted target)}
        >>= ( `shouldBe`
                ( Left (NotMounted "/mnt/two-thousand")
                , [Executed (checkMounted source), Executed (checkMounted target)]
                )
            )
    it "送り元がマウントされていなければ、送り先も確かめずに止まる" do
      source <- mapperNamed "gideon"
      backedUp bothMounted{failing = (== checkMounted source)}
        >>= (`shouldBe` (Left (NotMounted "/mnt/gideon"), [Executed (checkMounted source)]))
    it "送り元のスナップショットを取れなければ、送らない" do
      source <- mapperNamed "gideon"
      (result, events) <- backedUp sentBefore{failing = (== createSnapshot source "backup")}
      result `shouldBe` Left (CommandFailed (createSnapshot source "backup") (ExitFailure 1))
      drop 3 events `shouldBe` [Executed (createSnapshot source "backup")]
    it "転送に失敗したら、掃除も検証もしない" do
      pair <- gideonToTwoThousand
      (result, events) <- backedUp sentBefore{failing = (== transferSnapshots pair)}
      result `shouldBe` Left (CommandFailed (transferSnapshots pair) (ExitFailure 1))
      drop 4 events `shouldBe` [Executed (transferSnapshots pair)]
    it "検証でエラーが見つかれば失敗する" do
      target <- mapperNamed "two-thousand"
      (result, _) <- backedUp sentBefore{failing = (== scrub target)}
      result `shouldBe` Left (CommandFailed (scrub target) (ExitFailure 1))
