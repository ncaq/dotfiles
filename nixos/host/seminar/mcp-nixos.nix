/**
  mcp-nixosをHTTPエンドポイントで提供します。
  以下のURLで提供しているので、
  MCPクライアントには以下のURLを入力してください。
  `https://mcp-nixos.ncaq.net/mcp`
  読み取り専用のMCPサーバなので認証情報は不要です。
  万が一の危険を減らすために仮想マシンで隔離しています。

  mcp-nixos(fastmcp)自体はfaviconを提供しないため、
  Caddyを前段に置いてfaviconとトップページを直接配信しています。
  以前はCloudflareのリダイレクトルールでGitHub上のfaviconに302で誘導していましたが、
  MCPクライアントのfaviconリゾルバ(Google s2など)はクロスホストのリダイレクトを追跡せず、
  サブドメインにfaviconが無いと判定して親ドメインncaq.netのfaviconに、
  フォールバックしてしまうため、200で直接返す方式に変更しました。
*/
{
  pkgs,
  config,
  hardening,
  localLib,
  ...
}:
let
  # ホスト側のTAPインタフェース名。
  # VMの定義とsystemd-networkdと帯域制限と出口の制限が同じ名前を使うので1箇所に置く。
  tap = "vm-mcp-nixos";
  # TAPのホスト側とゲスト側のネットワークの定義。
  tapNetwork = localLib.microvmTap {
    inherit tap;
    addr = config.machineAddresses.mcp-nixos;
  };
  # mcp-nixosリポジトリのwebサイトで使われているfaviconです。
  # コミットをpinして取得の再現性を保証します。
  favicon = pkgs.fetchurl {
    url = "https://raw.githubusercontent.com/utensils/mcp-nixos/30530114f777483d2443ebc8347c3330387e66ea/website/public/favicon/favicon.ico";
    hash = "sha256-uapx8X64FusNDFjj1NN0nLm9cbXMP04TVvaJVpoWJuk=";
  };
  indexHtml = pkgs.writeText "mcp-nixos-index.html" ''
    <!doctype html>
    <html>
      <head>
        <meta charset="utf-8" />
        <meta name="viewport" content="width=device-width, initial-scale=1" />
        <title>mcp-nixos.ncaq.net</title>
        <link rel="icon" href="/favicon.ico" />
      </head>
      <body>
        <h1>mcp-nixos.ncaq.net</h1>
        <p>
          This host serves
          <a href="https://github.com/utensils/mcp-nixos">mcp-nixos</a>
          as a remote MCP server.
        </p>
        <p>MCP endpoint: <code>https://mcp-nixos.ncaq.net/mcp</code></p>
      </body>
    </html>
  '';
  webRoot = pkgs.runCommand "mcp-nixos-webroot" { } ''
    mkdir -p $out
    cp ${favicon} $out/favicon.ico
    cp ${indexHtml} $out/index.html
  '';
in
{
  # 仮に脆弱性があった場合の被害を最小限に抑えるため仮想マシンで動かします。
  microvm.vms.mcp-nixos = {
    inherit pkgs;
    config = {
      system.stateVersion = "26.05";
      microvm = {
        hypervisor = "cloud-hypervisor";
        vsock.cid = config.microvmCid.mcp-nixos;
        vcpu = 1;
        # ピークが約500MiB(NixOS基盤 + Python + mcp-nixos + caddy込み)なので、
        # 約30%の余裕を持って640MiBにしています。
        mem = 640;
        interfaces = [
          {
            type = "tap";
            id = tap;
            mac = "02:00:00:00:00:31"; # 末尾バイトはゲストIPアドレスに対応
          }
        ];
        # ストアは、ゲストのクロージャだけを入れた読み取り専用のerofsのディスクイメージで渡します。
        # イメージはmicrovm.nixがホストのビルドの中で作ります。
        # ホストの`/nix/store`はvirtiofsで共有しません。
        #
        # 共有すると、ゲストがファイルを開くたびにホストのvirtiofsdとの往復になります。
        # 起動は大量の小さなファイルを開くので、そのほとんどがこの往復の待ちになっていました。
        # イメージならファイルを探して開くところまでがゲストの中で済み、
        # 手元のテストVMの中で測ると、起動が12.2秒から3.9秒になりました。
        # ホスト側でvirtiofsdを起動して待つ2秒強も要らなくなります。
        #
        # 隔離も強くなります。
        # mcp-nixosには`/nix/store`の下の指定されたパスを読んで返す機能があるので、
        # 共有していると、認証の無いこのサーバを通してホストのストアのファイルを外から読めます。
        # イメージに入るのはゲスト自身のクロージャだけです。
        #
        # 代わりに、ゲストのクロージャが変わるたびに約640MBのイメージを作り直します。
        # 作るのは数秒で、古いイメージはホストの世代と一緒にGCで消えます。
        #
        # イメージの圧縮はmicrovm.nixの既定のlz4hcのままにします。
        # ホストのbtrfsが圧縮するので無圧縮でも置き場所は困りませんが、
        # ブートテストではテストVMがイメージを9p越しに読むので、読む量の少ない圧縮ありのほうが速く、
        # 無圧縮(1.1GB)では起動が3.9秒から4.8秒に延びました。
        storeOnDisk = true;
      };
      networking = {
        hostName = "mcp-nixos";
        firewall.allowedTCPPorts = [ 8080 ]; # Cloudflare Tunnelから転送されるポートです。
      };
      # faviconとトップページを直接配信し、
      # MCPエンドポイントはmcp-nixosへ転送します。
      # TLSはCloudflareが終端するのでHTTPのみです。
      # ホスト名なしのポート指定にすることでCaddyの自動HTTPSを無効にしています。
      # なおCaddyのreverse_proxyはtext/event-streamを検出すると、
      # 自動でバッファリングを無効にするため、
      # MCPのStreamable HTTP(SSE)向けの追加設定は不要です。
      services.caddy = {
        enable = true;
        virtualHosts.":8080".extraConfig = ''
          handle /mcp* {
            reverse_proxy http://[::1]:8081
          }
          handle {
            root * ${webRoot}
            file_server
          }
        '';
      };
      systemd = {
        network = tapNetwork.guest;
        services.mcp-nixos-http = {
          description = "mcp-nixos HTTP server";
          after = [ "network.target" ];
          wantedBy = [ "multi-user.target" ];
          # PythonはlibffiがW^X違反のメモリを使うことがあるため、
          # MemoryDenyWriteExecuteは設定しません。
          serviceConfig = removeAttrs hardening.network [ "MemoryDenyWriteExecute" ] // {
            # mcp-nixosはHTTPトランスポートをネイティブにサポートしているので、
            # 環境変数で設定して直接起動します。
            # パスは未指定だとデフォルトの`/mcp`になり、前段Caddyの転送先と一致します。
            # 外部からはCaddy経由でアクセスするのでループバックのみで待ち受けます。
            # ステートレスにして、リクエストごとに完結させます。
            # 読み取り専用の問い合わせに答えるだけで、セッションに持つ状態がありません。
            # サーバが再起動してもクライアントのセッションが切れず、
            # Mackerelのチェックもセッションを作らずに`ping`を投げられます。
            Environment = [
              "MCP_NIXOS_TRANSPORT=http"
              "MCP_NIXOS_HOST=::1"
              "MCP_NIXOS_PORT=8081"
              "MCP_NIXOS_STATELESS_HTTP=true"
            ];
            ExecStart = "${pkgs.mcp-nixos}/bin/mcp-nixos";
            DynamicUser = true;
            Restart = "always";
            RestartSec = 5;
          };
        };
      };
    };
  };
  # mcp-nixosの出口はインターネットだけ。
  # search.nixos.orgやGitHubやcache.nixos.orgのような公開APIへ問い合わせる読み取り専用のサーバで、
  # 名前解決も`lib/microvm-tap.nix`の通り公開DNSへ投げる。
  # 自宅LANやtailnetや他のコンテナへ出る理由は無い。
  # TAPはコンテナのvethと違って名前を導けないので、VMの定義と同じ名前を明示する。
  local.machineEgress.mcp-nixos = {
    interface = tap;
    internet = true;
  };

  systemd = {
    network = {
      enable = true;
      networks = tapNetwork.host;
    };
    # DoS攻撃に加担しないように、
    # 一応帯域制限をかけておきます。
    services.mcp-nixos-traffic-control = {
      description = "Traffic control for mcp-nixos microVM";
      requires = [ "microvm-tap-interfaces@mcp-nixos.service" ];
      after = [ "microvm-tap-interfaces@mcp-nixos.service" ];
      bindsTo = [ "microvm-tap-interfaces@mcp-nixos.service" ];
      wantedBy = [ "microvm-tap-interfaces@mcp-nixos.service" ];
      serviceConfig = hardening.network // {
        Type = "oneshot";
        RemainAfterExit = true;
        ExecStart =
          "${pkgs.iproute2}/bin/tc qdisc replace dev ${tap} root tbf"
          + " rate 100mbit burst 10mbit latency 400ms";
        # tcはnetlink経由でqdiscを設定するだけなので、
        # CAP_NET_ADMINとAF_NETLINKだけ許可する。
        CapabilityBoundingSet = [ "CAP_NET_ADMIN" ];
        RestrictAddressFamilies = [
          "AF_NETLINK"
          "AF_UNIX"
        ];
      };
    };
  };
}
