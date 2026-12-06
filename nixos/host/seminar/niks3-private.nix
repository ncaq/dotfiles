{
  config,
  inputs,
  localLib,
  ...
}:
let
  addr = config.machineAddresses.niks3-private;
  # コンテナ内のniks3が待ち受けるポート。
  # ホスト側の中継Caddyも同じ番号のloopbackで待ち受ける。
  # niks3-publicのコンテナも同じ番号を使うが、あちらは自分のnetnsの中なので衝突しない。
  port = 5751;
in
{
  # privateNetworkのコンテナへはホストのCaddyで中継する。
  # `open-webui/tailscale-serve.nix`と同じ構成で、
  # `tailscale serve`の転送先をリモートのアドレスにするのを避けている。
  #
  # ホスト名なしのアドレスにしてHTTPだけで待ち受ける。
  # ホスト名を書くとCaddyが自動HTTPSを有効にしてしまう。
  services.caddy.virtualHosts.":${toString port}".extraConfig = ''
    bind [::1]
    reverse_proxy http://[${addr.guest6}]:${toString port}
  '';

  containers.niks3-private = {
    local = {
      postgres = true;
      garageBucket = true;
      # APIトークンと署名鍵は`niks3-secret.nix`が渡す。
      niks3Secrets = true;
    };
    config = {
      imports = [ inputs.niks3.nixosModules.niks3 ];
      networking = {
        firewall.allowedTCPPorts = [ port ];
        # 同じサーバ上にあるのにわざわざCloudflare Tunnelを経由すると無駄なので、
        # 同じサーバ上のCaddy経由でGarageコンテナに接続します。
        # CaddyがLet's Encrypt証明書(DNS-01)でTLS terminationし、
        # GarageへはHTTPで転送します。
        # presigned URLはhttps://garage.ncaq.net/...のままなので、
        # 外部クライアントはCloudflare Tunnel経由でアクセスできます。
        # 向ける名前とアドレスは`caddy.nix`が持っています。
        hosts = config.local.caddyMachineHosts.niks3-private;
      };
      services = {
        niks3 = {
          enable = true;
          user = "niks3-private";
          group = "niks3-private";
          httpAddr = "[::]:${toString port}";
          database = {
            createLocally = false;
            connectionString = "postgres:///niks3-private?host=/run/postgresql";
          };
          s3 = {
            endpoint = "garage.ncaq.net";
            bucket = "niks3-private";
            region = "garage";
            useSSL = true;
            accessKeyFile = "/run/garage-setup/niks3-private/s3-access-key";
            secretKeyFile = "/run/garage-setup/niks3-private/s3-secret-key";
          };
          # landing pageと`/api/cache-config`でsubstituterとして案内されるURL。
          # `/api/cache-config`を読んでsubstituterを設定するのはGitHub Actionsの`Mic92/niks3-action`だけで、
          # CIはtailnetに居ないのでCloudflare Tunnel経由の方にする。
          # tailnetの端末は`localLib.niks3PrivateTailscaleUrl`を直接substituterにしているので影響しない。
          cacheUrl = "https://niks3-private.ncaq.net";
          # privateリポジトリの成果物を置くので、
          # readにも認証を要求する。
          # 要求するかどうかは下のOIDCのruleが`read`を明示しているかだけで決まり、
          # 経路ごとには分けられないので、tailnetの端末もnetrcでAPIトークンを送る(`nixos/core/niks3.nix`)。
          # niks3は`Cache-Control`を付けないので、
          # Cloudflareは`Authorization`の付いたリクエストへの応答をキャッシュしない。
          # 認証の無いリクエストへの401もキャッシュされないので、
          # `.nar.zst`がCloudflareの既定でキャッシュされる拡張子でも、
          # エッジから認証なしでNARが配られることはない。
          readProxy.enable = true;
          # nix-cache-infoで広告する優先順位(数値が小さいほど高優先)。
          # tailnet経由のこちらの方がniks3-public(デフォルトの30)より高速なため、
          # クライアント側でsubstituterの順序に依存せず選ばれるようにします。
          priority = 20;
          oidc.providers.github = {
            issuer = "https://token.actions.githubusercontent.com";
            audience = "https://niks3-private.ncaq.net";
            # niks3-publicに載せられないprivateリポジトリのCIが、
            # 自分でキャッシュを更新して次の自分のCIから読めるようにする。
            # 書き込めるトークンがあれば任意の中身をサーバの署名付きで置けるので、
            # 発行元の絞り方はniks3-publicに揃える(`niks3-public.nix`)。
            boundClaims = {
              repository_owner = [ "ncaq" ];
              # アカウント名は変更や再取得がありえるので、不変の数値IDでも確かめる。
              # `gh api users/ncaq --jq .id`で得られる。
              repository_owner_id = [ "2913112" ];
              # publicリポジトリの成果物はniks3-publicへ載せるので、
              # こちらはprivateリポジトリだけに絞る。
              repository_visibility = [ "private" ];
              # 書き込み権限の無い人が起動できるのにベースリポジトリの権限で動く、
              # `pull_request_target`や`workflow_run`や`issue_comment`などを締め出す。
              event_name = [
                "merge_group"
                "pull_request"
                "push"
                "schedule"
                "workflow_dispatch"
              ];
            };
            # `read`を明示しないとreadの認証が有効にならず、
            # インターネットからprivateリポジトリの成果物が読めてしまう。
            # `write`が`read`を含むのは認証した後のスコープの判定だけで、
            # readに認証を要求するかどうかの判定には効かない。
            scopes = [
              "read"
              "write"
            ];
          };
        };
      };
    };
  };

  local = {
    # tailnetの端末向けの入口。
    # privateリポジトリのCI向けの入口はCloudflare Tunnelで、
    # `cloudflare-tunnel.nix`がコンテナへ直接繋ぐ。
    # どちらの入口でもreadとwriteの両方に認証が要る。
    # 全権限を持つ静的なAPIトークンは、
    # 漏れてもtailnetの中からしか使えないように、
    # インターネット側ではCloudflareのWAFで拒否している(infra.ncaq.netの`cloudflare/security.tf`)。
    tailscaleServe.services.niks3-private = {
      service = localLib.niks3PrivateTailscaleService;
      label = "niks3 private";
      inherit port;
    };

    # niks3-privateの出口。
    # GitHub ActionsからのOIDC認証で、
    # issuerのdiscoveryとJWKSをtoken.actions.githubusercontent.comから取るのでインターネットが要る。
    # garageへは上の`hosts`の通りホストのCaddyへ繋ぐので転送ではなくinputで届き、
    # それは`caddy.nix`が開けている。
    machineEgress.niks3-private.internet = true;
  };

  systemd.services."container@niks3-private" = {
    requires = [ "caddy.service" ];
    after = [ "caddy.service" ];
  };

  # Managed by sops-nix (`niks3-secret.nix`).
  # S3 keys are dynamically generated by garage-setup-niks3-private on each boot.
  # To create api_token and sign_key (first time only):
  # ```
  # API_TOKEN=$(openssl rand -base64 36)
  # nix key generate-secret --key-name niks3-private.ncaq.net-1 > /tmp/niks3-sign-key
  # ```
  # Then `sops secrets/niks3-private.yaml` and set:
  # ```
  # api_token: <base64>
  # sign_key: niks3-private.ncaq.net-1:<base64>
  # ```
  # The public key output from `nix key convert-secret-to-public` should be added
  # to nix.conf as `trusted-public-keys` on clients.
}
