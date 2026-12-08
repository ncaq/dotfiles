{
  pkgs,
  username,
  restrictMountOptions,
  ...
}:
{
  # gocryptfsで暗号化されたバックアップディレクトリを、
  # `sudo mount /mnt/noa/backup`で対話的にパスフレーズ入力してマウントできるようにする。
  fileSystems."/mnt/noa/backup" = {
    device = "/mnt/noa/backup.encrypted";
    fsType = "fuse.gocryptfs";
    options = [
      "noauto" # 起動時に自動マウントしない。
      "nofail" # 失敗を許容する。
      "allow_other" # 通常ユーザがアクセス出来るようにする。
    ]
    # バックアップの置き場所なので、
    # 中のファイルを実行することはない。
    # `nosuid`と`nodev`はgocryptfsが既定で付けるが、
    # 下の`/mnt/noa`と揃えて明示する。
    ++ restrictMountOptions;
  };
  environment.systemPackages = [ pkgs.gocryptfs ];
  systemd.tmpfiles.rules = [
    # gocryptfs backup mountpoint
    "d /mnt/noa/backup 0000 ${username} users -"
  ];
}
