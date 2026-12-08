# 使っているリムーバブルストレージのうち暗号化していないものを記述
{
  config,
  username,
  restrictMountOptions,
  ...
}:
let
  userConfig = config.users.users.${username};
  uid = toString userConfig.uid;
  gid = toString config.users.groups.${userConfig.group}.gid;
in
{
  fileSystems = {
    "/mnt/turugi" = {
      device = "/dev/disk/by-label/turugi";
      fsType = "exfat";
      options = [
        "noatime"
        "uid=${uid}"
        "gid=${gid}"
        "noauto"
      ]
      # exFATはパーミッションを持たないので、
      # 全てのファイルが実行できるように見える。
      # 外から持ち込んだものをそのまま実行しないように`noexec`も付ける。
      ++ restrictMountOptions;
    };
  };
  systemd.tmpfiles.rules = [
    "d /mnt/turugi 0000 root root -"
  ];
}
