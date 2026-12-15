-- | コマンドライン引数の解釈と、結果の終了コードへの変換。
--
-- `app/Main.hs`は環境を用意してここを呼ぶだけにする。
--
-- 1つのコマンドに`mount`と`unmount`と`backup`のサブコマンドを持つ。
-- `module.nix`がデバイスごとに引数を付けて、`mnt-<名前>`と`umnt-<名前>`と`backup-<名前>`として包む。
--
-- lensの`argument`はoptparse-applicativeの位置引数と名前がぶつかるので、Himariの側を隠す。
module RemovableCrypt.Cli
  ( run
  , runWith
  ) where

import Himari hiding (argument)
import Options.Applicative
import RemovableCrypt.Backup (backup)
import RemovableCrypt.BackupPair (backupPair)
import RemovableCrypt.DeviceId (DeviceId, parseDeviceId)
import RemovableCrypt.Failure (Failure (..))
import RemovableCrypt.MapperName (MapperName, mountPoint, parseMapperName)
import RemovableCrypt.Mount (MountRequest (..), mount)
import RemovableCrypt.MountOption (MountOption, splitMountOptions)
import RemovableCrypt.SnapshotPolicy (SnapshotPolicy, parseSnapshotPolicy)
import RemovableCrypt.System (System, realSystem)
import RemovableCrypt.Unmount (Problem (..), unmount)
import RemovableCrypt.UserName (invokingUser)

data Operation
  = Mount MapperName DeviceId [MountOption] [MountOption] SnapshotPolicy
  | Unmount MapperName SnapshotPolicy
  | -- | 送り元と送り先。
    Backup MapperName MapperName
  deriving stock (Eq, Show)

-- | プロセスの環境変数と実際のシステムで実行する。
run :: (MonadLogger m, MonadThrow m, MonadUnliftIO m) => [String] -> m ()
run argv = do
  environment <- getEnvironment
  runWith realSystem (\name -> convert <$> lookup (convert name) environment) argv

-- | システムへの操作と環境変数を引く関数を受け取って実行する。
--
-- 失敗した時は理由をログに出して`ExitFailure 1`にする。
-- 引数が誤っている時は、使い方を標準エラー出力へ出して`ExitFailure 1`にする。
runWith
  :: (MonadLogger m, MonadThrow m, MonadUnliftIO m)
  => System m
  -> (Text -> Maybe Text)
  -> [String]
  -> m ()
runWith system lookupVariable argv = do
  operation <- liftIO (handleParseResult (execParserPure defaultPrefs parserInfo argv))
  handle report case operation of
    Mount name deviceId mountOptions btrfsMountOptions snapshots -> do
      owner <- maybe (throwM UnknownInvokingUser) pure (invokingUser lookupVariable)
      mount
        system
        MountRequest{name, deviceId, mountOptions, btrfsMountOptions, owner, snapshots}
    Unmount name snapshots -> do
      problems <- unmount system name snapshots
      for_ problems (logWarnN . describe name)
      unless (null problems) (throwM (ExitFailure 1))
    Backup sourceName targetName ->
      maybe (throwM SameBackupDevice) (backup system) (backupPair sourceName targetName)
 where
  report :: (MonadLogger m, MonadThrow m) => Failure -> m a
  report failure = do
    logErrorN (convert (displayException failure))
    throwM (ExitFailure 1)
  describe name = \case
    SnapshotFailed -> "アンマウントの前のスナップショットを取れませんでした"
    UnmountFailed -> convert (mountPoint name) <> "をアンマウントできませんでした"
    RemoveMountPointFailed -> convert (mountPoint name) <> "を消せませんでした"
    DetachFailed -> "復号を解けませんでした"

parserInfo :: ParserInfo Operation
parserInfo =
  info
    (operationParser <**> helper)
    (progDesc "Mount, unmount and back up encrypted removable devices")

operationParser :: Parser Operation
operationParser =
  hsubparser
    ( command "mount" (info mountParser (progDesc "Decrypt and mount the device"))
        <> command
          "unmount"
          (info (Unmount <$> nameOption <*> snapshotsOption) (progDesc "Unmount and lock"))
        <> command
          "backup"
          (info backupParser (progDesc "Send snapshots of a mounted device to another one"))
    )

backupParser :: Parser Operation
backupParser =
  Backup
    <$> mapperNameOption "source" "Device mapper name of the device to back up"
    <*> mapperNameOption "target" "Device mapper name of the device to store the snapshots"

mountParser :: Parser Operation
mountParser =
  Mount
    <$> nameOption
    <*> option
      (maybeReader (parseDeviceId . convert))
      (long "device-id" <> metavar "ID" <> help "Device ID under /dev/disk/by-id/")
    <*> mountOptions "mount-options" "Comma-separated mount options for every filesystem"
    <*> mountOptions "btrfs-mount-options" "Comma-separated additional mount options for btrfs"
    <*> snapshotsOption
 where
  -- 同じ名前を何度も書ける形にはせず、カンマ区切りの1つの必須のオプションにする。
  -- デバイスごとのラッパは宣言した引数の後ろへ呼び出し元の引数をそのまま足すので、
  -- 何度も書ける形だと、sudo越しに呼ぶ人が宣言に無い`suid`や`dev`を足せてしまう。
  -- 必須にしておけば、ラッパが既に指定しているので、2回目の指定として弾かれる。
  mountOptions name description =
    option
      (splitMountOptions . convert <$> str @String)
      (long name <> metavar "OPTIONS" <> help description)

-- | 真偽のスイッチにはせず、値を取る必須のオプションにする。
-- 理由は`mountParser`のマウントオプションと同じで、
-- sudo越しに呼ぶ人がラッパの指定を後ろから覆せないようにするため。
snapshotsOption :: Parser SnapshotPolicy
snapshotsOption =
  option
    (maybeReader (parseSnapshotPolicy . convert))
    ( long "snapshots"
        <> metavar "on|off"
        <> help "Whether to take snapper snapshots of the device itself"
    )

nameOption :: Parser MapperName
nameOption = mapperNameOption "name" "Device mapper name, also used as /mnt/NAME"

mapperNameOption :: String -> String -> Parser MapperName
mapperNameOption name description =
  option
    (maybeReader (parseMapperName . convert))
    (long name <> metavar "NAME" <> help description)
