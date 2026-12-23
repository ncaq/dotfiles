{ restrictMountOptions, ... }:
{
  # プリインストールされているWindowsのパーティションを同じディスクに残すので、
  # 1つのディスクでのデュアルブートに対応していないdiskoは使えない。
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
