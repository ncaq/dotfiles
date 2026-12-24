{
  config,
  pkgs,
  socketProxyd,
  ...
}:
let
  # ホストから使う管理CLI。
  forgejoWrapper = pkgs.writeShellApplication {
    name = "forgejo";
    runtimeInputs = with pkgs; [ nixos-container ];
    text = ''
      exec nixos-container run forgejo -- forgejo "$@"
    '';
  };
  addr = config.machineAddresses.forgejo;
  garageAddr = config.machineAddresses.garage.guest6;
  tailscaleInterface = config.services.tailscale.interfaceName;
  sshPort = 2222;
in
{
  containers.forgejo = {
    local = {
      postgres = true;
      # LFSオブジェクトをgarage(S3互換)に保存します。
      garageBucket = true;
      persist = [ "/var/lib/forgejo" ];
    };
    config =
      { config, ... }:
      {
        networking.firewall = {
          allowedTCPPorts = [
            8080 # http
          ];
          # sshへ繋いでくるのはホストの中継だけで、vethのホスト側のアドレスから来る。
          extraInputRules = ''
            ip6 saddr ${addr.host6} tcp dport ${toString sshPort} accept comment "forgejo ssh from the host"
          '';
        };
        services.forgejo = {
          enable = true;
          # LFSサーバ機能(`LFS_START_SERVER`)を有効化し、
          # `LFS_JWT_SECRET`も自動生成します。
          # 保存先は下の`settings.lfs`でminio(garage)に切り替えます。
          lfs.enable = true;
          database = {
            type = "postgres";
            # データベースはPostgreSQLのコンテナが作るので(`postgresql-client.nix`)、
            # NixOSによる作成は無効にします。
            createDatabase = false;
            socket = "/run/postgresql";
          };
          settings = {
            server = {
              HTTP_PORT = 8080;
              SSH_PORT = sshPort;
              DOMAIN = "forgejo.ncaq.net";
              ROOT_URL = "https://forgejo.ncaq.net/";
              SSH_DOMAIN = "ssh.forgejo.ncaq.net";
              START_SSH_SERVER = true;
            };
            service = {
              DISABLE_REGISTRATION = true;
            };
            repository = {
              DEFAULT_BRANCH = "master";
            };
            lfs = {
              STORAGE_TYPE = "minio";
              MINIO_ENDPOINT = "[${garageAddr}]:3900";
              MINIO_BUCKET = "forgejo";
              MINIO_LOCATION = "garage";
              # 内部のIP直アクセスのためSSLは不要。
              MINIO_USE_SSL = false;
              # コンテナ間はIP直アクセスのためpath style。
              MINIO_BUCKET_LOOKUP = "path";
            };
          };
          # S3キーはgarage-setupが起動ごとに生成するため、
          # LoadCredential経由でファイルから読み込みます。
          secrets.lfs = {
            MINIO_ACCESS_KEY_ID = "/run/garage-setup/forgejo/s3-access-key";
            MINIO_SECRET_ACCESS_KEY = "/run/garage-setup/forgejo/s3-secret-key";
          };
        };
        # コンテナ内で管理CLIコマンドを使えるようにします。
        environment.systemPackages = [ config.services.forgejo.package ];
      };
  };

  # forgejoの出口。
  # LFSオブジェクトは上の`settings.lfs`の通りgarageのS3 APIへ置く。
  # ミラーの取得やwebhookの送信や外部アバターの取得にはインターネットが要る。
  # PostgreSQLはUnixソケットで、外からの到達はCloudflare Tunnelとホストのsshの中継なので、
  # それ以外の経路は要らない。
  local.machineEgress.forgejo = {
    internet = true;
    destinations = [
      {
        address = garageAddr;
        tcpPorts = [ 3900 ];
      }
    ];
  };

  environment.systemPackages = [ forgejoWrapper ];

  # sshはtailnetからだけ受け付ける。
  # `ssh.forgejo.ncaq.net`はseminarのtailnetのアドレスを指している。
  networking.firewall.extraInputRules = ''
    iifname "${tailscaleInterface}" ip saddr ${config.local.tailscale.ipv4Range} tcp dport ${toString sshPort} accept comment "forgejo ssh from tailnet"
    iifname "${tailscaleInterface}" ip6 saddr ${config.local.tailscale.ipv6Range} tcp dport ${toString sshPort} accept comment "forgejo ssh from tailnet"
  '';

  # ホストのsshの待ち受けをコンテナへ中継する。
  # DNATで転送しない理由は`nixos/container/socket-proxyd.nix`に書いている。
  systemd = {
    services.forgejo-ssh-proxy = {
      description = "Forward ssh connections to the forgejo container";
      requires = [ "container@forgejo.service" ];
      after = [ "container@forgejo.service" ];
      serviceConfig = socketProxyd {
        address = addr.guest6;
        port = sshPort;
      };
    };
    sockets.forgejo-ssh-proxy = {
      description = "ssh socket forwarded to the forgejo container";
      # tailnetのアドレスは起動の時点ではまだ無いことがあるので、全てのアドレスで待ち受けて、
      # 繋いでよい相手は上の`networking.firewall.extraInputRules`で絞る。
      listenStreams = [ (toString sshPort) ];
      wantedBy = [ "sockets.target" ];
    };
  };
}
