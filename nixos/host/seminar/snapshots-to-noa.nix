/**
  snapperが取得済みのスナップショットを、
  snbk(snapper-backup)でnoa(HDD RAID1C3)へbtrfs send/receiveで増分転送する。

  転送するsnapperのconfigは`local.snapshotsToNoa.<config>`で宣言する。
  属性名が転送元のsnapperのconfigの名前になる。
  転送元のconfigの`SUBVOLUME`などは使う側で宣言して、
  ここでは世代の上限と、転送と、転送先の掃除だけを足す。

  # 転送先

  転送先は`/mnt/noa/backup-snapshots/seminar/<config>/.snapshots`。
  snbkが転送先に作る`<番号>/info.xml`と`<番号>/snapshot`は、
  snapperの`.snapshots`の中身と同じ形をしている。
  転送先の名前を`.snapshots`にすると、
  親のディレクトリを`SUBVOLUME`とするsnapperのconfig(`noa-backup-seminar-<config>`)から見えるので、
  転送先に残す世代をsnapperのtimeline cleanupに決めさせられる。

  # 世代の上限

  転送元はSSDなので、古い世代はnoaに任せて少なく残す。
  hourlyとdailyの下限は全ホストに共通のrootの設定(`nixos/kernel/snapper.nix`)と同じ2にする。
  monthlyとyearlyは古い世代がnoaにあるので、
  空き容量が逼迫した時はSSDの上から全て消してよい。

  転送先の下限は転送元の上限以上にする。
  転送元に残っている世代を転送先で消すと、
  snbkは足りないものとして次の回に転送し直すので、
  消しては送り直すことを繰り返してしまう。
  hourlyは古い世代を残す意味が薄いので、転送先も転送元の上限と同じ単一の値にする。
  単一の値は範囲のmin=maxとして扱われるので、
  hourlyだけは`FREE_LIMIT`による追加の削除の対象にならない。
  転送元に残っている世代を転送先が先に消してはいけないので、これで意図通り。

  # ユニット

  snapperに同梱されているsnbkのユニットを、configごとの名前に写して使う。
  `systemd.packages`へsnapperを丸ごと渡すと、
  NixOSのsnapperのモジュールが自分で定義している`snapper-timeline`などまで、
  同梱のユニットへのdrop-inに変わってしまう。

  同梱のユニットをNixの評価の中で`builtins.readFile`して書き足すと、
  評価のためだけにsnapperを取得するIFDになるので、
  ユニットはそのまま置いて、変えたいところはNixOSが生成するdrop-inで足す。

  同梱のユニットは`--automatic`の付いた全てのconfigを1つのユニットでまとめて転送する。
  configごとに転送の頻度を変えたいので、
  configごとのユニットから`--backup-config`で1つだけを転送する。
*/
{
  config,
  lib,
  pkgs,
  hardening,
  ...
}:
let
  cfg = config.local.snapshotsToNoa;
  backupRoot = "/mnt/noa/backup-snapshots";
  hostRoot = "${backupRoot}/seminar";
  backupConfigOf = name: "seminar-${name}";
  serviceOf = name: "snapper-backup-${name}";
  # 転送先の`.snapshots`の親で、転送先のsnapperのconfigの`SUBVOLUME`になる。
  backupSubvolumeOf = name: "${hostRoot}/${name}";
  backupUnits = pkgs.runCommand "snapper-backup-units" { } (
    ''
      mkdir -p "$out/lib/systemd/system"
    ''
    + lib.concatMapStrings (name: ''
      cp ${pkgs.snapper}/lib/systemd/system/snapper-backup.service "$out/lib/systemd/system/${serviceOf name}.service"
    '') (lib.attrNames cfg)
  );
  # 上流のユニットはcapabilityなどを既に選んで絞っているので、そこは変えずに足りない分を足す。
  # 転送先は`target-mode = "local"`でネットワークを使わず、
  # snapperdとはD-Busで話すので、UNIXソケット以外を閉じる。
  # `lib/systemd-hardening.nix`の`unixSocket`から以下を除く。
  #
  # - `ProtectSystem`:
  #   転送先を`ReadWritePaths`で開けるとマウントが増えて、
  #   `btrfs receive`がサブボリュームを辿れずに失敗する
  # - `CapabilityBoundingSet`と`NoNewPrivileges`: 上流の指定を残す
  # - `PrivateDevices`と`RestrictSUIDSGID`と`ProtectKernelModules`:
  #   上流が残している`CAP_MKNOD`と`CAP_FSETID`と`CAP_SYS_MODULE`を落としたり無効にしたりする。
  #   スナップショットの中のデバイスファイルやsetuidされたファイルを復元できなくなる
  #
  # `ProtectHome`は上流が`WorkingDirectory=/root`にしているので読み取り専用に留める。
  backupHardening =
    removeAttrs hardening.unixSocket [
      "ProtectSystem"
      "CapabilityBoundingSet"
      "NoNewPrivileges"
      "PrivateDevices"
      "RestrictSUIDSGID"
      "ProtectKernelModules"
    ]
    // {
      ProtectHome = "read-only";
    };
  limitOption =
    description:
    lib.mkOption {
      type = lib.types.ints.unsigned;
      inherit description;
    };
  periods = [
    "hourly"
    "daily"
    "monthly"
    "yearly"
  ];
  # hourly以外の周期。転送先で範囲を持つ。
  rangePeriods = lib.remove "hourly" periods;
in
{
  options.local.snapshotsToNoa = lib.mkOption {
    type = lib.types.attrsOf (
      lib.types.submodule (
        { name, config, ... }:
        {
          options = {
            targetSnapshots = lib.mkOption {
              type = lib.types.str;
              readOnly = true;
              default = "${backupSubvolumeOf name}/.snapshots";
              defaultText = lib.literalExpression ''"${hostRoot}/''${name}/.snapshots"'';
              description = "転送先の`.snapshots`。スナップショットを読む側が使う。";
            };
            sourceLimit = lib.genAttrs periods (period: limitOption "転送元に残す${period}の世代の上限。");
            targetMinimum = lib.genAttrs rangePeriods (
              period:
              lib.mkOption {
                type = lib.types.ints.unsigned;
                default = config.sourceLimit.${period};
                defaultText = lib.literalExpression "sourceLimit.${period}";
                description = ''
                  転送先に残す${period}の世代の下限。
                  空き容量が逼迫した時にもここまでは残す。
                  転送元の上限より小さくはできない。
                '';
              }
            );
            targetLimit = lib.genAttrs rangePeriods (period: limitOption "転送先に残す${period}の世代の上限。");
            onCalendar = lib.mkOption {
              type = lib.types.str;
              description = ''
                転送する時刻。
                snapperがスナップショットを作る毎時0分とは重ならないようにずらす。
              '';
            };
          };
        }
      )
    );
    default = { };
    description = "noaへ転送するsnapperのconfig。属性名は転送元のconfigの名前。";
  };

  config = lib.mkIf (cfg != { }) {
    assertions = lib.concatLists (
      lib.mapAttrsToList (
        name: transfer:
        map (period: {
          assertion = transfer.targetMinimum.${period} >= transfer.sourceLimit.${period};
          message = "local.snapshotsToNoa.${name}: 転送先の${period}の下限が転送元の上限より小さいと、消しては送り直すことになります";
        }) rangePeriods
      ) cfg
    );

    environment.etc = lib.mapAttrs' (
      name: transfer:
      lib.nameValuePair "snapper/backup-configs/${backupConfigOf name}.json" {
        text = builtins.toJSON {
          config = name;
          target-mode = "local";
          # 上流のユニットの`--automatic`で拾われないようにする。
          # 転送はconfigごとのユニットが`--backup-config`で行う。
          automatic = false;
          source-path = config.services.snapper.configs.${name}.SUBVOLUME;
          target-path = transfer.targetSnapshots;
        };
      }
    ) cfg;

    systemd = {
      packages = [ backupUnits ];
      services = lib.mapAttrs' (
        name: transfer:
        lib.nameValuePair (serviceOf name) {
          # 転送の最中に設定を適用してユニットが変更扱いになっても、
          # 途中で止められてやり直しにならないようにする。
          # タイマーで起動するので、次の回は新しい定義で動く。
          restartIfChanged = false;
          # `/mnt/noa`は`nofail`なので、
          # マウントに失敗してもブートは進む。
          # マウントされていない時に転送すると、
          # ルートのSSDの上の空のディレクトリへスナップショットを丸ごと書き込むので、
          # マウントを必須にする。
          unitConfig.RequiresMountsFor = transfer.targetSnapshots;
          # 転送先のサブボリュームは`noa-tmpfiles.service`がマウントの後に作るので、
          # それより後に順序付ける。
          after = [ "noa-tmpfiles.service" ];
          serviceConfig = backupHardening // {
            # snbkには転送元に無いスナップショットを消す`delete`しか無く、
            # `transfer-and-delete`だと転送先は転送元の鏡にしかならない。
            # 転送先はHDDで広いので、転送元より古い世代まで残したい。
            # 転送だけを行わせて、消すのは転送先のsnapperのconfigに任せる。
            # 空の代入で上流の`ExecStart`を消してから指定する。
            ExecStart = [
              ""
              "${pkgs.snapper}/sbin/snbk --verbose --backup-config ${backupConfigOf name} transfer"
            ];
            # `nixos/kernel/snapper.nix`の`lowPriority`と同じ意図で、btrfs send/receiveの転送を低優先度にする。
            Nice = 19;
            CPUSchedulingPolicy = "idle";
            IOSchedulingClass = "idle";
            IOWeight = 10;
          };
        }
      ) cfg;
      timers = lib.mapAttrs' (
        name: transfer:
        lib.nameValuePair (serviceOf name) {
          description = "Transfer snapper snapshots of ${name} to noa";
          wantedBy = [ "timers.target" ];
          timerConfig.OnCalendar = transfer.onCalendar;
        }
      ) cfg;
      # snapperは`SUBVOLUME`と、その中の`.snapshots`の両方がbtrfsのサブボリュームであることを求める。
      # `v`はbtrfsの上ならサブボリュームを作る。
      # 一番上の`backup-snapshots`はdiskoでも宣言しているが、
      # diskoはフォーマットの時にしか作らないので、ここでも作る。
      # スナップショットを置く2つはrootだけが辿れるようにする。
      # 古い世代には、後から権限を絞ったファイルの古い版が残っている。
      # 保持期間が長いので、他のユーザから読める期間も長くなってしまう。
      # snapperが`.snapshots`に求めるのは所有者がrootでグループに書き込ませないことだけなので、
      # `0700`でも使える。
      tmpfiles.rules = [
        "v ${backupRoot} 0755 root root -"
        "d ${hostRoot} 0755 root root -"
      ]
      ++ lib.concatLists (
        lib.mapAttrsToList (name: transfer: [
          "v ${backupSubvolumeOf name} 0700 root root -"
          "v ${transfer.targetSnapshots} 0700 root root -"
        ]) cfg
      );
    };

    services.snapper.configs = lib.mkMerge (
      lib.mapAttrsToList (name: transfer: {
        # 転送元。
        ${name} = {
          TIMELINE_LIMIT_HOURLY = "2-${toString transfer.sourceLimit.hourly}";
          TIMELINE_LIMIT_DAILY = "2-${toString transfer.sourceLimit.daily}";
          TIMELINE_LIMIT_MONTHLY = "0-${toString transfer.sourceLimit.monthly}";
          TIMELINE_LIMIT_YEARLY = "0-${toString transfer.sourceLimit.yearly}";
        };

        # 転送先に残す世代を決める。
        # スナップショットは作らず、snbkが転送してきたものを掃除するだけ。
        # 転送されたスナップショットの`info.xml`は転送元と同じで、
        # timelineの掃除対象の印が付いている。
        "noa-backup-${backupConfigOf name}" = {
          SUBVOLUME = backupSubvolumeOf name;

          TIMELINE_CREATE = false;
          TIMELINE_CLEANUP = true;

          TIMELINE_LIMIT_HOURLY = toString transfer.sourceLimit.hourly;
          TIMELINE_LIMIT_DAILY = "${toString transfer.targetMinimum.daily}-${toString transfer.targetLimit.daily}";
          TIMELINE_LIMIT_MONTHLY = "${toString transfer.targetMinimum.monthly}-${toString transfer.targetLimit.monthly}";
          TIMELINE_LIMIT_YEARLY = "${toString transfer.targetMinimum.yearly}-${toString transfer.targetLimit.yearly}";

          # 空き容量が逼迫した時に世代数の下限まで追加で削除する。
          # 範囲指定が必要な理由やSPACE_LIMITを使わない理由は、
          # rootの設定がある`nixos/kernel/snapper.nix`に書いている。
          FREE_LIMIT = "0.2";
        };
      }) cfg
    );
  };
}
