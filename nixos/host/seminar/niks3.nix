/**
  Nixのバイナリキャッシュのniks3を、インスタンスごとにNixOS Containerで動かす定義。

  publicリポジトリの成果物を置く`niks3-public`と、
  privateリポジトリの成果物を置く`niks3-private`を、同じ定義から作る。
  インスタンスの間で分けるのは以下だけにして、他は全て揃える。

  - 名前で分けるもの。
    データベースとバケットとsopsの秘密情報とアドレスとユーザで、
    どれもインスタンスの名前をキーにする
  - 権限で分けるもの。
    下の`local.niks3.instances`に書く

  # 入口

  どのインスタンスも同じ3つの入口を持つ。

  - Cloudflare Tunnelの`<name>.ncaq.net`。
    インターネットから使う入口で、
    ingressは`cloudflare-tunnel.nix`が、WAFはinfra.ncaq.netの`cloudflare/seminar_niks3.tf`が持つ
  - Tailscale Serviceの`<name>.<tailnet>`。
    tailnetの端末が使う入口で、下の`local.tailscaleServe`が作る
  - ホストのCaddyの`<name>.ncaq.net`。
    seminarの上のGitHub Actionsのランナとynspiseが、
    Cloudflare Tunnelを往復せずに繋ぐ入口で、`caddy.nix`が作る

  # 認証

  書き込みに使える認証は2つある。

  - GitHub ActionsのOIDCのトークン。
    下の`boundClaims`で、自分のリポジトリの中で起きたワークフローだけに絞る
  - 全権限を持つ静的なAPIトークン。
    tailnetの端末からのpushと、`niks3-auto-upload`と、niks3-privateの読み出しのnetrcと、GCが使う。
    漏れてもtailnetの中からしか使えないように、
    `<name>.ncaq.net`の入口では拒否している。
    Cloudflare TunnelではCloudflareのWAFが、
    ホストのCaddyでは同じ条件の`caddy.nix`の設定が拒否する

  よって`<name>.ncaq.net`から書き込めるのはOIDCで認証したワークフローだけで、
  静的なAPIトークンはTailscale Serviceとホストの中からしか使えない。
  ランナのジョブは持ち込まれたコードが動くので、
  ホストのCaddyの入口もインターネットと同じ扱いにしている。

  # 秘密情報

  APIトークンと署名鍵は`niks3-secret.nix`が`secrets/<name>.yaml`から渡す。
  S3の鍵はGarageの`garage-setup-<name>`が起動のたびに作る。
  インスタンスを足す時は、以下で`api_token`と`sign_key`を作って、
  `sops secrets/<name>.yaml`で書き込む。

  ```console
  openssl rand -base64 36
  nix key generate-secret --key-name <name>.ncaq.net-1
  ```

  APIトークンはCloudflareのWAFがJWTと見分けるために、
  `ey`で始まらないことを確かめる。
  署名鍵の公開鍵は`nix key convert-secret-to-public`で得て、
  `lib/nix-caches.nix`に書く。
*/
{
  lib,
  config,
  inputs,
  localLib,
  ...
}:
let
  inherit (config.local.niks3) instances port;
in
{
  options.local.niks3 = {
    instances = lib.mkOption {
      type = lib.types.attrsOf (
        lib.types.submodule {
          options = {
            repositoryVisibility = lib.mkOption {
              type = lib.types.enum [
                "public"
                "private"
              ];
              description = ''
                OIDCで書き込みを許すGitHubのリポジトリの可視性。
                privateリポジトリの成果物を公開のキャッシュへ出さないように、
                publicのキャッシュへはpublicリポジトリだけが書き込める。
              '';
            };
            readAuth = lib.mkOption {
              type = lib.types.bool;
              description = "読み出しにも認証を要求するか。";
            };
            priority = lib.mkOption {
              type = lib.types.int;
              description = "nix-cache-infoで広告する優先順位。数値が小さいほど優先される。";
            };
          };
        }
      );
      readOnly = true;
      default = {
        niks3-public = {
          repositoryVisibility = "public";
          readAuth = false;
          # niks3の既定値。
          priority = 30;
        };
        niks3-private = {
          repositoryVisibility = "private";
          readAuth = true;
          # tailnet経由のこちらの方がniks3-publicより高速なため、
          # クライアント側でsubstituterの順序に依存せず選ばれるようにします。
          priority = 20;
        };
      };
      description = ''
        niks3のインスタンスの名前から、権限で分ける設定への対応。
        経路やコンテナの作りはここから全てのインスタンスへ同じものを組み立てる。
      '';
    };

    port = lib.mkOption {
      type = lib.types.port;
      readOnly = true;
      default = 5751;
      description = ''
        コンテナの中のniks3が待ち受けるポート。
        どのインスタンスも自分のnetnsの中で待ち受けるので同じ番号を使う。
      '';
    };

    endpoints = lib.mkOption {
      type = lib.types.attrsOf lib.types.str;
      readOnly = true;
      default = lib.mapAttrs (
        name: _: "[${config.machineAddresses.${name}.guest6}]:${toString config.local.niks3.port}"
      ) config.local.niks3.instances;
      description = ''
        インスタンスの名前から、コンテナの中のniks3へホストから繋ぐ`[アドレス]:ポート`への対応。
        Cloudflare TunnelやCaddyや監視が転送先や検査先に使う。
      '';
    };
  };

  config = {
    containers = lib.mapAttrs (name: instance: {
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
          hosts = config.local.caddyMachineHosts.${name};
        };
        services.niks3 = {
          enable = true;
          user = name;
          group = name;
          httpAddr = "[::]:${toString port}";
          database = {
            createLocally = false;
            connectionString = "postgres:///${name}?host=/run/postgresql";
          };
          s3 = {
            endpoint = "garage.ncaq.net";
            bucket = name;
            region = "garage";
            useSSL = true;
            accessKeyFile = "/run/garage-setup/${name}/s3-access-key";
            secretKeyFile = "/run/garage-setup/${name}/s3-secret-key";
          };
          # landing pageと`/api/cache-config`でsubstituterとして案内されるURL。
          # `/api/cache-config`を読んでsubstituterを設定するのはGitHub Actionsの`Mic92/niks3-action`などだけで、
          # CIはtailnetに居ないのでCloudflare Tunnel経由の方にする。
          # tailnetの端末は`localLib.niks3TailscaleUrl`を直接使うので影響しない。
          cacheUrl = "https://${name}.ncaq.net";
          # Garage S3 APIが匿名読み取りを未サポートのため、
          # 匿名で読めるniks3-publicも、niks3のread proxy経由で配信しています。
          # Garage v3.0で匿名アクセスが実装予定のようです。
          # [Allow anonymous access on the S3 endpoint](https://git.deuxfleurs.fr/Deuxfleurs/garage/issues/263)
          # よって実装されたらniks3-publicはS3直接読み取りを有効化して性能を改善する予定です。
          # 互換性のためread proxyは残したままにするかもしれませんが。
          # 今でもweb endpointを使えば匿名アクセスは可能かもしれませんが、
          # 正規の方法で匿名アクセスが実装予定なのにそういったトリッキーなことはしたくありません。
          #
          # readに認証を要求するインスタンスでも、
          # niks3は`Cache-Control`を付けないので、
          # Cloudflareは`Authorization`の付いたリクエストへの応答をキャッシュしない。
          # 認証の無いリクエストへの401もキャッシュされないので、
          # `.nar.zst`がCloudflareの既定でキャッシュされる拡張子でも、
          # エッジから認証なしでNARが配られることはない。
          # infra.ncaq.netの方でもキャッシュしないルールを掛けている。
          readProxy.enable = true;
          inherit (instance) priority;
          oidc.providers.github = {
            issuer = "https://token.actions.githubusercontent.com";
            audience = "https://${name}.ncaq.net";
            # 書き込めるトークンがあれば任意の中身をサーバの署名付きで置けるので、
            # 発行元をなるべく絞る。
            # PRのビルド結果もキャッシュに載せたいので`ref`では絞らず、
            # Renovateの起動した実行も載せたいので`actor`でも絞らない。
            boundClaims = {
              repository_owner = [ "ncaq" ];
              # アカウント名は変更や再取得がありえるので、不変の数値IDでも確かめる。
              # `gh api users/ncaq --jq .id`で得られる。
              repository_owner_id = [ "2913112" ];
              repository_visibility = [ instance.repositoryVisibility ];
              # 書き込み権限の無い人が起動できるのにベースリポジトリの権限で動く、
              # `pull_request_target`や`workflow_run`や`issue_comment`などを締め出す。
              # フォークからの`pull_request`にはそもそもトークンが発行されない。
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
            # 要求するかどうかは経路ごとには分けられないので、
            # tailnetの端末もnetrcでAPIトークンを送る(`nixos/core/niks3.nix`)。
            scopes = lib.optional instance.readAuth "read" ++ [ "write" ];
          };
        };
      };
    }) instances;

    local = {
      # tailnetの端末向けの入口。
      # 転送先をコンテナのアドレスにする条件は`nixos/core/tailscale-serve.nix`に書いている。
      tailscaleServe.services = lib.mapAttrs (name: _: {
        service = localLib.niks3TailscaleService name;
        label = name;
        address = config.machineAddresses.${name}.guest6;
        inherit port;
      }) instances;

      # 出口。
      # GitHub ActionsからのOIDC認証で、
      # issuerのdiscoveryとJWKSをtoken.actions.githubusercontent.comから取るのでインターネットが要る。
      # garageへは上の`hosts`の通りホストのCaddyへ繋ぐので転送ではなくinputで届き、
      # それは`caddy.nix`が開けている。
      machineEgress = lib.mapAttrs (_: _: { internet = true; }) instances;
    };

    systemd.services = lib.mapAttrs' (
      name: _:
      lib.nameValuePair "container@${name}" {
        requires = [ "caddy.service" ];
        after = [ "caddy.service" ];
      }
    ) instances;
  };
}
