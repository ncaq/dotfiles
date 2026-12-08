let
  # 実行ファイルやsetuidやデバイスファイルを置く用途の無いマウントに付ける。
  # 置かれたものが効かないようにする多層防御。
  # `/`には付けない。
  # 使い方を絞れずに、何が壊れるかを確かめきれないため。
  # `/nix/store`はnixpkgsの`boot.nixStoreMountOpts`が、
  # 起動時に`ro,nosuid,nodev`のbind mountを重ねているので、ここでは付けない。
  # ストアは実行ファイルの置き場所なので`noexec`は付けられない。
  restrictMountOptions = [
    "nosuid"
    "nodev"
    "noexec"
  ];
in
{
  # diskoは一つのディスクでのデュアルブートには対応していない。
  # よってプリインストールされているWindowsのパーティションを残す必要があるためdiskoは使えない。
  fileSystems = {
    # Windowsと共有しているが、
    # マウントオプションが効くのはLinuxから見た時だけ。
    "/efi" = {
      device = "/dev/disk/by-label/nixos-esp";
      fsType = "vfat";
      options = [
        "noatime"
        "fmask=0077"
        "dmask=0077"
      ]
      ++ restrictMountOptions;
    };
    "/" = {
      device = "/dev/mapper/nixos-root";
      fsType = "btrfs";
      options = [
        "noatime"
        "compress=zstd"
        "subvol=@"
      ];
    };
    "/nix/store" = {
      device = "/dev/mapper/nixos-root";
      fsType = "btrfs";
      options = [
        "noatime"
        "compress=zstd"
        "subvol=@nix-store"
      ];
    };
    "/swap" = {
      device = "/dev/mapper/nixos-root";
      fsType = "btrfs";
      options = [
        "noatime"
        "subvol=@swap"
      ]
      ++ restrictMountOptions;
    };
    "/var/log" = {
      device = "/dev/mapper/nixos-root";
      fsType = "btrfs";
      options = [
        "noatime"
        "compress=zstd"
        "subvol=@var-log"
      ]
      ++ restrictMountOptions;
    };
    # スナップショットの中の古い世代のsetuidの実行ファイルを、
    # ここから実行できないようにする。
    "/.snapshots" = {
      device = "/dev/mapper/nixos-root";
      fsType = "btrfs";
      options = [
        "noatime"
        "compress=zstd"
        "subvol=@snapshots"
      ]
      ++ restrictMountOptions;
    };
  };
  swapDevices = [
    {
      device = "/swap/swapfile";
      size = 32 * 1024;
    }
  ];
}
