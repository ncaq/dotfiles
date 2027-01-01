/**
  bulletのOllamaを優先して、繋がらなければseminarのOllamaへ回す。

  bulletのGPU推論はseminarのCPU推論より圧倒的に速いため、
  bulletの電源が入っていればそちらを使いたい。
  ただし優先順位は接続する側だけでは表現できない。

  - Open WebUIの`OLLAMA_BASE_URLS`は複数のOllamaを登録できるが、
    同名モデルへのリクエストは`random.choice`で振り分けられる
  - Home AssistantのOllamaの統合は、1つの設定に1つのURLしか持てない

  そこでseminarのCaddyで優先順位付きのフェイルオーバを行う。
  tailnetの端末はTailscale Serviceの`svc:ollama`から、
  seminarのコンテナはvethのホスト側アドレスから、同じCaddyへ繋ぐ。

  # コンテナを`svc:ollama`へ繋がない理由

  コンテナはtailnetに参加していないので、MagicDNSを引けず、tailnetへの転送も許していない。
  繋ぐには、名前解決と転送の許可の両方に`svc:ollama`のアドレスを書くことになる。
  そのアドレスはTailscaleが決めるので、Serviceを作り直して変わると、
  評価もビルドも通ったままコンテナからだけ繋がらなくなる。

  # bulletとseminarの両方から`svc:ollama`を広告しない理由

  Tailscale Serviceは複数のホストから広告できて、
  既定ではtailnetへ先に参加したホストが選ばれるので、bulletが優先される。
  しかしServiceを広告しているホストから出た接続は、
  tailscaledが必ず自分で受けるので、他のホストへは行かない。
  seminarからは常にseminarのOllamaへ届くことになり、
  コンテナのためのCaddyは結局要る。

  # 救えない場合

  救えるのはbulletへ接続できない場合だけで、
  bulletは起動しているのにOllamaのコンテナが上がらない場合は救えない。
  その状態でもホスト側のsocketはlistenしているのでTCPの接続自体は即座に成立し、
  proxyの疎通待ちが終わるまで接続は受理されたまま無応答になる。
  Caddyは応答を待ち続けてフォールバックせず、最終的に502を返す。

  アクティブヘルスチェックを足せばこれも検出できるが採用しない。
  プローブもTailscale Service経由でホスト側のsocketへ届くため、
  `health_interval`ごとにsocket activationが発火して、
  使っていない間はGPUもメモリも消費しないという設計が成立しなくなる。
*/
{
  lib,
  config,
  localLib,
  ...
}:
let
  # ホストのloopbackの11434番ではseminar自身のOllamaのproxyが待ち受けているので、番号を分ける。
  port = 11435;
  cfg = config.local.ollamaFailover;
  tailnet = config.local.tailscale.tailnet;
  # コンテナの中の`/etc/hosts`でだけ引ける名前。
  hostName = "ollama";
  hostAddressOf = name: config.machineAddresses.${name}.host6;
  # 使いたい順のホスト名。
  # GPUのbulletを先に書き、落ちていればCPUのseminarへ回す。
  hosts = [
    "bullet"
    "seminar"
  ];
  # 1つの`reverse_proxy`の中でhttpとhttpsのupstreamは混在できないため、
  # seminar自身のOllamaにもHTTPSのTailscale Service経由で繋ぐ。
  # 自分のServiceへの経路はtailscaledの中で完結する。
  upstreams = map (
    host:
    localLib.ollamaTailscaleUrl {
      hostName = host;
      inherit tailnet;
    }
  ) hosts;
in
{
  options.local.ollamaFailover = {
    clients = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ ];
      example = [ "open-webui" ];
      description = ''
        フェイルオーバ付きのOllamaへ繋ぐコンテナの名前。
        ここに書いたコンテナの中からだけ、`url`へ繋がる。
      '';
    };
    url = lib.mkOption {
      type = lib.types.str;
      readOnly = true;
      default = "http://${hostName}:${toString port}";
      description = ''
        `clients`のコンテナの中からOllamaへ繋ぐ時のURL。
        ホストのCaddyが待ち受けて、bulletとseminarのOllamaへ優先順位付きで振り分ける。
        tailnetの端末からは、代わりに`svc:ollama`へ繋ぐ。
      '';
    };
  };

  config = {
    # アドレスはコンテナごとに違うので、中からはどのコンテナでも同じ名前で引けるようにする。
    containers = lib.genAttrs cfg.clients (name: {
      config.networking.hosts.${hostAddressOf name} = [ hostName ];
    });

    local.tailscaleServe.services.ollama-failover = {
      service = "svc:ollama";
      label = "Ollama failover";
      inherit port;
    };

    # `nixos/core/tailscale-serve.nix`のリダイレクタと同じく、ホスト名なしのアドレスにしてHTTPだけで待ち受ける。
    services.caddy.virtualHosts.":${toString port}" = {
      # loopbackは`svc:ollama`の転送先。
      listenAddresses = [ "[::1]" ] ++ map (name: "[${hostAddressOf name}]") cfg.clients;
      extraConfig = ''
        reverse_proxy ${lib.concatStringsSep " " upstreams} {
          # 並び順で最初に使えるupstreamを選ぶ。
          lb_policy first
          # 既定の0では他のupstreamへ再試行しないので、
          # bulletが落ちているときにseminarへ回らず502になる。
          lb_try_duration 5s
          lb_try_interval 500ms
          # パッシブヘルスチェックを有効にする。
          # これがないと`lb_policy first`が最初のupstreamを不健全と認識しない。
          # https://github.com/caddyserver/caddy/issues/4432
          fail_duration 30s
          transport http {
            # bulletが落ちているとTailVIPへの接続はRSTではなく無応答になるため、
            # 既定の3秒より短くして`lb_try_duration`の中に収める。
            dial_timeout 1s
            # アイドル接続を抱え続けると、bulletが落ちた後もプールに残った接続へ投げてしまう。
            # tailnetの経路が消えるだけでソケットは開いたままに見えるため、
            # 接続し直さない限り`dial_timeout`が効かず応答を永久に待つ。
            # 既定の2分は長すぎるので、次のリクエストが繋ぎ直す程度まで縮める。
            # 連続したリクエストの間だけは再利用が効く。
            # 推論時間の長さに比べればプールからの破棄によるオーバヘッドは誤差レベル。
            keepalive 5s
          }
          # Tailscale Serviceは名前ごとに証明書とVIPを持つので、
          # Hostヘッダも選ばれたupstreamのものへ揃える。
          header_up Host {upstream_hostport}
        }
      '';
    };

    # 宣言したコンテナのvethからCaddyへの接続だけを許可する。
    # ここで開くのはOllama本体ではなくフェイルオーバを行うCaddyだが、
    # その先は認証のないOllamaなので`ve-*`のワイルドカードでは開けない。
    # `ve-*`で開くと、他のコンテナで動く外部由来のコードからも到達できてしまう。
    # 宛先も条件にする理由は`nixos/isolate/machine-egress.nix`の冒頭に書いている。
    networking.firewall.extraInputRules = lib.concatMapStrings (name: ''
      iifname "${
        config.local.machineEgress.${name}.interface
      }" ip6 daddr ${hostAddressOf name} tcp dport ${toString port} accept comment "Ollama failover from ${name}"
    '') cfg.clients;
  };
}
