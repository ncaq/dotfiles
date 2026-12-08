{ restrictMountOptions, ... }:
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
