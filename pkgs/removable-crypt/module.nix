{
  pkgs,
  lib,
  config,
  ...
}:
let
  cfg = config.programs.removable-crypt;

  dmNamePattern = "[a-zA-Z0-9][a-zA-Z0-9#+=@_.:-]*";

  deviceIdType = lib.types.strMatching dmNamePattern // {
    description = "device ID under /dev/disk/by-id/ (alphanumeric, #+-.:=@_)";
  };

  deviceType = lib.types.submodule {
    options = {
      deviceId = lib.mkOption {
        type = deviceIdType;
        description = "ID of the device under `/dev/disk/by-id/`";
        example = "usb-JetFlash_Transcend_32GB_25XSK57XTBIHQODC-0:0-part1";
      };
      mountOptions = lib.mkOption {
        type = lib.types.listOf lib.types.str;
        default = [ "noatime" ];
        description = "Mount options to use for all filesystems";
        example = [
          "noatime"
          "nodiratime"
        ];
      };
      btrfsMountOptions = lib.mkOption {
        type = lib.types.listOf lib.types.str;
        default = [ "compress=zstd" ];
        description = "Additional mount options to use when the filesystem is btrfs";
        example = [ "compress=zstd" ];
      };
      backupTarget = lib.mkOption {
        type = lib.types.nullOr lib.types.str;
        default = null;
        description = ''
          Name of another device to send the snapper snapshots of this device to.
          Both must be btrfs. Run `backup-<name>` after mounting both.
        '';
        example = "two-thousand";
      };
    };
  };

  # 送り元の世代数の上限。
  # 送り先に残す世代数の下限にも同じ値を使う。
  # 送り元に残っている世代を送り先で消すと、
  # snbkは足りないものとして次の回に送り直すので、
  # 消しては送り直すことを繰り返してしまう。
  sourceLimitMax = 10;

  # スナップショットを送る組。
  # 名前と置き場所は`src/RemovableCrypt/BackupPair.hs`と同じ規則で組み立てる。
  # 片方を変える時はもう片方も変える。
  backups = lib.mapAttrsToList (source: device: rec {
    inherit source;
    target = device.backupTarget;
    # snbkのbackup configの名前と、送り先の世代を掃除するsnapperのconfigの名前。
    name = "${target}-backup-${source}";
    subvolume = "/mnt/${target}/backup-snapshots/${source}";
  }) (lib.filterAttrs (_name: device: device.backupTarget != null) cfg.devices);

  # マウントとアンマウントの時に、デバイス自身のスナップショットを取るか。
  # 他のデバイスのスナップショットを受け取るデバイスは、
  # 自分の中身を持たないので、取っても空のスナップショットが溜まるだけになる。
  # 取らないデバイスにはsnapperのconfigも作らない。
  takesOwnSnapshots = name: cfg.snapper && !(lib.any (backup: backup.target == name) backups);

  # マウントとアンマウントの中身。`pkgs/removable-crypt`にあります。
  removable-crypt = pkgs.removable-crypt.override {
    systemd = config.systemd.package;
  };

  # デバイスごとの`mnt-<名前>`と`umnt-<名前>`と、
  # `backupTarget`がある時の`backup-<名前>`。
  # サブコマンドとデバイスごとの引数を付けて包みます。
  mkCommands =
    name: device:
    let
      # 自身のスナップショットを取るかも、呼び出し元が覆せないように必ず渡します。
      snapshotArguments = [
        "--snapshots"
        (if takesOwnSnapshots name then "on" else "off")
      ];
      mountArguments = [
        "mount"
        "--name"
        name
        "--device-id"
        device.deviceId
        # マウントオプションは、空でも必ずカンマ区切りの1つの引数として渡します。
        # ここで指定しておくと、呼び出し元が後ろへ同じオプションを足しても2回目の指定として弾かれます。
        "--mount-options"
        (lib.concatStringsSep "," device.mountOptions)
        "--btrfs-mount-options"
        (lib.concatStringsSep "," device.btrfsMountOptions)
      ]
      ++ snapshotArguments;
      unmountArguments = [
        "unmount"
        "--name"
        name
      ]
      ++ snapshotArguments;
      backupArguments = [
        "backup"
        "--source"
        name
        "--target"
        device.backupTarget
      ];
      # `--add-flags`の値はラッパのスクリプトへそのまま埋まるので、
      # 引数ごとにクォートしてから、ビルドのシェルに渡すためにもう一度クォートします。
      flags = arguments: lib.escapeShellArg (lib.escapeShellArgs arguments);
    in
    pkgs.runCommand "removable-crypt-${name}" { nativeBuildInputs = [ pkgs.makeWrapper ]; } ''
      makeWrapper ${lib.getExe removable-crypt} $out/bin/${lib.escapeShellArg "mnt-${name}"} \
        --add-flags ${flags mountArguments}
      makeWrapper ${lib.getExe removable-crypt} $out/bin/${lib.escapeShellArg "umnt-${name}"} \
        --add-flags ${flags unmountArguments}
      ${lib.optionalString (device.backupTarget != null) ''
        makeWrapper ${lib.getExe removable-crypt} $out/bin/${lib.escapeShellArg "backup-${name}"} \
          --add-flags ${flags backupArguments}
      ''}
    '';

  allCommands = lib.mapAttrsToList mkCommands cfg.devices;

in
{
  options.programs.removable-crypt = {
    enable = lib.mkEnableOption "encrypted removable device management";

    devices = lib.mkOption {
      type = lib.types.attrsOf deviceType;
      default = { };
      description = "manage these removable encrypted devices";
      example = lib.literalExpression ''
        {
          two-thousand.deviceId = "usb-JetFlash_Transcend_32GB_25XSK57XTBIHQODC-0:0-part1";
        };
      '';
    };

    snapper = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = ''
        Automatically generate snapper configs for btrfs devices,
        and take snapshots of each device when mounting and unmounting it.
        When false, no device gets a config or takes snapshots.
        A device that is the backupTarget of another device never gets its own config
        and never takes snapshots of itself, because it only stores the received snapshots.
      '';
    };
  };

  config = lib.mkIf (cfg.enable && cfg.devices != { }) {
    assertions =
      let
        invalidNames = lib.filter (name: builtins.match dmNamePattern name == null) (
          lib.attrNames cfg.devices
        );
      in
      [
        {
          assertion = invalidNames == [ ];
          message = ''
            programs.removable-crypt.devices:
            invalid device name(s): ${lib.concatStringsSep ", " invalidNames}.
            Names must match ${dmNamePattern}.
          '';
        }
      ]
      ++ map (backup: {
        assertion = backup.target != backup.source && cfg.devices ? ${backup.target};
        message = ''
          programs.removable-crypt.devices.${backup.source}.backupTarget:
          must name another device, but is ${backup.target}.
        '';
      }) backups
      # 送り先は自身のスナップショットを取らず、snapperのconfigも持たないので、
      # さらに別のデバイスへ送る送り元にはなれない。
      # 止めないと評価は通り、`backup-<送り先>`が実行の時に失敗する。
      ++ map (backup: {
        assertion = !(cfg.devices ? ${backup.target}) || cfg.devices.${backup.target}.backupTarget == null;
        message = ''
          programs.removable-crypt.devices.${backup.target}.backupTarget:
          ${backup.target} receives snapshots from ${backup.source}, so it cannot send its own.
        '';
      }) backups
      ++ lib.optional (backups != [ ]) {
        # 送り元のスナップショットはsnapperのconfigから作るので、無ければ送るものが無い。
        assertion = cfg.snapper;
        message = "programs.removable-crypt: backupTarget requires snapper to be enabled.";
      };
    environment.systemPackages = allCommands;

    # snbkは`/etc/snapper/backup-configs/<名前>.json`のファイル名を、backup configの名前にする。
    # 送るのは両方を挿してマウントした時だけなので、
    # snbkのtimerで自動で送らせる`automatic`は切る。
    environment.etc = lib.listToAttrs (
      map (
        backup:
        lib.nameValuePair "snapper/backup-configs/${backup.name}.json" {
          text = builtins.toJSON {
            config = backup.source;
            target-mode = "local";
            automatic = false;
            source-path = "/mnt/${backup.source}";
            target-path = "${backup.subvolume}/.snapshots";
          };
        }
      ) backups
    );

    services.snapper.configs = lib.mkIf cfg.snapper (
      lib.mapAttrs (name: _device: {
        SUBVOLUME = "/mnt/${name}";
        # スナップショットの作成と掃除は`removable-crypt`がマウント時とアンマウント時に行う。
        # systemdのtimerに任せると、挿していない間はマウントポイントが無くて失敗する。
        TIMELINE_CREATE = false;
        TIMELINE_CLEANUP = false;

        # マウント時に実行する`snapper cleanup timeline`が読む。
        # 空き容量が逼迫した時に世代数の下限まで追加で削除する。
        # 範囲指定が必要な理由やSPACE_LIMITを使わない理由は、
        # rootの設定がある`nixos/native-linux/snapper.nix`に書いている。
        TIMELINE_LIMIT_HOURLY = "2-${toString sourceLimitMax}";
        TIMELINE_LIMIT_DAILY = "2-${toString sourceLimitMax}";
        TIMELINE_LIMIT_MONTHLY = "2-${toString sourceLimitMax}";
        TIMELINE_LIMIT_YEARLY = "2-${toString sourceLimitMax}";
        FREE_LIMIT = "0.2";
      }) (lib.filterAttrs (name: _device: takesOwnSnapshots name) cfg.devices)
      # 送り先に残す世代を決める。
      # スナップショットは作らず、snbkが送ってきたものを`backup-<名前>`の中で掃除するだけ。
      # 送られたスナップショットの`info.xml`は送り元と同じで、timelineの掃除対象の印が付いている。
      // lib.listToAttrs (
        map (
          backup:
          lib.nameValuePair backup.name {
            SUBVOLUME = backup.subvolume;
            TIMELINE_CREATE = false;
            TIMELINE_CLEANUP = false;

            # 下限を`sourceLimitMax`にしている理由は`sourceLimitMax`に書いている。
            # hourlyは古い世代を残す意味が薄いので単一の値にして、それ以外を長く残す。
            # 単一の値は範囲のmin=maxとして扱われるので、
            # hourlyは`FREE_LIMIT`による追加の削除の対象にならない。
            TIMELINE_LIMIT_HOURLY = toString sourceLimitMax;
            TIMELINE_LIMIT_DAILY = "${toString sourceLimitMax}-30";
            TIMELINE_LIMIT_MONTHLY = "${toString sourceLimitMax}-36";
            TIMELINE_LIMIT_YEARLY = "${toString sourceLimitMax}-20";
            FREE_LIMIT = "0.2";
          }
        ) backups
      )
    );
  };
}
