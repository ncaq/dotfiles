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
  disko.devices = {
    disk = {
      main = {
        type = "disk";
        device = "/dev/disk/by-id/nvme-WD_BLACK_SN8100_2000GB_25221P800034";
        content = {
          type = "gpt";
          partitions = {
            ESP = {
              size = "2G";
              type = "EF00";
              content = {
                type = "filesystem";
                format = "vfat";
                mountpoint = "/efi";
                mountOptions = [
                  "noatime"
                  "fmask=0077"
                  "dmask=0077"
                ]
                ++ restrictMountOptions;
              };
            };
            nixos-root = {
              size = "100%";
              type = "8300";
              content = {
                type = "btrfs";
                subvolumes = {
                  "@" = {
                    mountpoint = "/";
                    mountOptions = [
                      "noatime"
                      "compress=zstd"
                    ];
                  };
                  "@nix-store" = {
                    mountpoint = "/nix/store";
                    mountOptions = [
                      "noatime"
                      "compress=zstd"
                    ];
                  };
                  "@swap" = {
                    mountpoint = "/swap";
                    mountOptions = [
                      "noatime"
                    ]
                    ++ restrictMountOptions;
                  };
                  "@var-log" = {
                    mountpoint = "/var/log";
                    mountOptions = [
                      "noatime"
                      "compress=zstd"
                    ]
                    ++ restrictMountOptions;
                  };
                  # スナップショットの中の古い世代のsetuidの実行ファイルを、
                  # ここから実行できないようにする。
                  "@snapshots" = {
                    mountpoint = "/.snapshots";
                    mountOptions = [
                      "noatime"
                      "compress=zstd"
                    ]
                    ++ restrictMountOptions;
                  };
                };
              };
            };
          };
        };
      };
    };
  };
  swapDevices = [
    {
      device = "/swap/swapfile";
      size = 32 * 1024;
    }
  ];
}
