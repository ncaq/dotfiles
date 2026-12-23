{
  pkgs,
  lib,
  config,
  username,
  seminarCifs,
  ...
}:
let
  userConfig = config.users.users.${username};
  inherit (seminarCifs) baseMountOptions mkRetryService waitForSeminar;
in
lib.mkMerge [
  {
    environment.systemPackages = with pkgs; [ cifs-utils ];
  }
  # seminarサーバのchihiro共有を自動マウントする。
  # 共有にはパスワードで接続するので、それを復号できるホストでだけマウントする。
  (lib.mkIf config.local.keyHolder.capabilities.encrypt {
    local.chihiro.mountPoint = "/mnt/chihiro";

    systemd = {
      # `fileSystems`ではなく`systemd.mounts`を使用する理由:
      # NixOSの`fileSystems`はfstabエントリのみ生成し、
      # systemd mountユニットはsystemd-fstab-generatorが実行時に動的生成する。
      # しかし`switch-to-configuration`は静的ユニットファイルを直接開こうとするため、
      # ライブスイッチ時に"Failed to open unit file"エラーが発生する(nixpkgs#398523)。
      # `systemd.mounts`を使えば静的ユニットファイルが生成され、この問題を回避できる。
      mounts = [
        {
          requires = [ "network-online.target" ];
          wants = [
            "seminar-online.service"
            "sops-install-secrets.service"
            "tailscale-online.service"
          ];
          after = [
            "network-online.target"
            "seminar-online.service"
            "sops-install-secrets.service"
            "tailscale-online.service"
          ];
          # 失敗した時の扱いは`seminar-cifs.nix`の`mkRetryService`に書いている。
          unitConfig = {
            OnFailure = [ "mnt-chihiro-retry.service" ];
            StartLimitIntervalSec = 600;
            StartLimitBurst = 5;
          };
          # `multi-user.target`から直接引かずに、
          # 下の`cifs-mount.target`を挟んでブートをブロックしないようにする。
          wantedBy = [ "cifs-mount.target" ];
          what = "//seminar/chihiro";
          where = "/mnt/chihiro";
          type = "cifs";
          options = lib.concatStringsSep "," (
            baseMountOptions config.sops.templates."cifs-credentials".path
            ++ [
              "uid=${toString userConfig.uid}"
              "gid=${toString config.users.groups.${userConfig.group}.gid}"
              # デフォルトの0755/0755だとファイルが実行可能に見えてしまうため、
              # ファイルから実行ビットを落とす。
              # 所有グループ(users)への書き込み許可も維持する。
              "dir_mode=0775"
              "file_mode=0664"
              # systemdはデフォルトだと`Before=remote-fs.target`を追加する。
              # `nofail`を指定することでその挙動が抑制され、
              # `remote-fs.target`経由のブートブロックを防ぐ。
              "nofail"
            ]
          );
          mountConfig = {
            TimeoutSec = 30;
          };
        }
      ];

      services = {
        seminar-online = {
          description = "Wait for seminar SMB port to be reachable";
          wants = [
            "network-online.target"
            "tailscale-online.service"
          ];
          after = [
            "network-online.target"
            "tailscale-online.service"
          ];
          serviceConfig = {
            Type = "oneshot";
            RemainAfterExit = true;
            # seminarがダウンしている場合に永久に待たないよう上限を設ける。
            # 失敗してもマウント側はwantsなので試行自体は行われ、nofailで害はない。
            TimeoutStartSec = 300;
            ExecStart = lib.getExe waitForSeminar;
          };
        };

        mnt-chihiro-retry = mkRetryService {
          name = "mnt-chihiro";
          description = "Retry mounting /mnt/chihiro after failure";
          mountUnit = "mnt-chihiro.mount";
        };
      };

      targets.cifs-mount = {
        description = "CIFS Network Mounts";
        wantedBy = [ "multi-user.target" ];
        # systemd.target(5)により、
        # ターゲットとそれが`Wants=`で引き込んだユニットの両方が`DefaultDependencies=yes`の場合、
        # 暗黙的に`After=`が追加される。
        # `DefaultDependencies=false`を設定することで、
        # `multi-user.target`が暗黙的に`After=cifs-mount.target`を追加するのを防ぎ、
        # ブートをブロックしない。
        unitConfig.DefaultDependencies = false;
      };

      tmpfiles.rules = [
        "d /mnt/chihiro 0000 root root -"
      ];
    };

    sops = {
      templates."cifs-credentials" = {
        # サーバ側が固定でユーザ名`ncaq`を期待しているのでハードコーディングしている。
        content = ''
          username=ncaq
          password=${config.sops.placeholder."cifs-password"}
        '';
        mode = "0400";
      };
      secrets."cifs-password" = {
        sopsFile = ../../secrets/samba.yaml;
        key = "password";
        mode = "0400";
      };
    };
  })
]
