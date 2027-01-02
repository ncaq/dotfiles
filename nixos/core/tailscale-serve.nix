/**
  ホスト上のポートをTailscale Serviceとしてtailnet内へ公開するモジュール。

  公開したいモジュールが`local.tailscaleServe.services.<name>`を設定する。
  Serviceを1つも設定しないホストには何も足さない。

  ```nix
  {
    local.tailscaleServe.services.ollama = {
      service = "svc:ollama-bullet";
      label = "Ollama";
      port = 11434;
      socket = "ollama-proxy.socket";
    };
  }
  ```
*/
{
  pkgs,
  lib,
  config,
  hardening,
  localLib,
  ...
}:
let
  cfg = config.local.tailscaleServe;
  tailscale = config.services.tailscale.package;
  # `tailscale serve --service=`はtailscaledのprefsにある`AdvertiseServices`を、
  # 読み込んでから書き戻す形で更新する。
  # ホストが複数のServiceを公開していると、
  # systemdが順序を持たないユニットを同時に起動した際に更新が互いを上書きして、
  # advertiseされないServiceが出る。
  # 実際にbulletで複数のServiceを同時に再起動すると、
  # 毎回どれかが落ちる状態を再現している。
  # 落ちたServiceはDNSこそ引けるので、
  # 接続がタイムアウトするまで気付けない。
  #
  # ホスト上の全てのserveユニットで同じロックを取り、
  # Serviceの登録と解除を直列に実行する。
  lockFile = "/run/lock/tailscale-serve.lock";
  serialize = command: "${lib.getExe' pkgs.util-linux "flock"} ${lockFile} ${command}";
  # 同じServiceを指している属性の組。無ければ空文字列。
  duplicateServices = localLib.duplicates.formatDuplicates lib.id (
    lib.mapAttrsToList (name: serveCfg: lib.nameValuePair name serveCfg.service) cfg.services
  );
in
{
  options.local.tailscaleServe = {
    services = lib.mkOption {
      type = lib.types.attrsOf (
        lib.types.submodule {
          options = {
            service = lib.mkOption {
              type = lib.types.strMatching "^svc:[^[:space:]]+$";
              description = "`svc:`から始まるTailscale Service名。";
              example = "svc:ollama-bullet";
            };

            label = lib.mkOption {
              type = lib.types.str;
              description = "ユニットのdescriptionに出る人間向けの表示名。";
              example = "Ollama";
            };

            protocol = lib.mkOption {
              type = lib.types.enum [
                "http"
                "tcp"
              ];
              default = "http";
              description = ''
                転送先が話すプロトコル。
                `http`ではServiceの443番でTLSを終端して、80番からはHTTPSへリダイレクトする。
                `tcp`ではHTTPではないプロトコルのために、Serviceの`port`番を転送先へそのまま流す。
                TLSは付かないが、tailnetの中の通信はWireGuardで暗号化される。

                `tcp`の時は、infra.ncaq.netの`tailscale/service.tf`と`tailscale/access-policy.tf`でも、
                そのポートを開ける必要がある。
              '';
            };

            address = lib.mkOption {
              type = localLib.ipv6AddressType;
              default = "::1";
              description = ''
                転送先のIPv6アドレス。括弧を付けずに書く。
                既定はホストのloopbackで、
                privateNetworkのコンテナへ直接転送する時はコンテナのアドレスを渡す。
              '';
              example = "fdf2:a855:5a3f:100::121";
            };

            port = lib.mkOption {
              type = lib.types.port;
              description = "転送先のポート番号。";
            };

            socket = lib.mkOption {
              type = lib.types.nullOr lib.types.str;
              default = null;
              description = ''
                転送先をオンデマンド起動するsocketユニット名。
                常時起動している転送先ならnullのままでよい。
              '';
              example = "ollama-proxy.socket";
            };
          };
        }
      );
      default = { };
      description = ''
        tailnet内へ公開するTailscale Service。
        ユニット名は、Service名から`svc:`を除いた`tailscale-serve-<Service名>`になる。
      '';
    };

    redirectPort = lib.mkOption {
      type = lib.types.port;
      readOnly = true;
      default = 8880;
      description = ''
        Tailscale ServeのHTTPリスナが転送する、HTTPSリダイレクタのポート。
        Caddyがloopbackで待ち受けて、Serveの`--http=80`がここへ転送する。
        待ち受ける側と転送する側の両方が同じ番号を必要とするので1箇所に集める。
      '';
    };
  };

  config = lib.mkIf (cfg.services != { }) {
    # ユニット名をService名から決めるので、重複すると片方の公開が黙って消える。
    assertions = [
      {
        assertion = duplicateServices == "";
        message = "local.tailscaleServe.services: 同じServiceを指す属性があります: ${duplicateServices}";
      }
    ];

    systemd.services = lib.mapAttrs' (
      _name: serveCfg:
      let
        # 転送先がsocket activationのproxyなら、そのsocketユニットを依存に足して、
        # tailnet経由の初回アクセスでもオンデマンド起動が機能するようにする。
        socketUnits = lib.optional (serveCfg.socket != null) serveCfg.socket;
        serve =
          listen: target:
          serialize "${tailscale}/bin/tailscale serve --service=${serveCfg.service} ${listen} ${target}";
        target = "[${serveCfg.address}]:${toString serveCfg.port}";
      in
      # 属性名ではなくService名から決めて、Service名を変えると別のユニットになるようにする。
      # 下の`stopIfChanged`を切ると、変更のあったユニットは`ExecStop`も新しい定義で動く。
      # 同じユニットのままだと新しい名前をdrainして、古いServiceが公開されたまま残る。
      # 別のユニットになれば、古い方は構成から消えたものとして、古い定義のまま止められる。
      lib.nameValuePair "tailscale-serve-${lib.removePrefix "svc:" serveCfg.service}" {
        description = "Tailscale Serve for ${serveCfg.label}";
        requires = [ "tailscaled.service" ];
        wants = [
          "caddy.service"
          "tailscale-online.service"
        ]
        ++ socketUnits;
        after = [
          "caddy.service"
          "tailscale-online.service"
          "tailscaled.service"
        ]
        ++ socketUnits;
        wantedBy = [ "multi-user.target" ];
        # tailnetからの入口なので、
        # 設定の適用の間ずっと止めておかずに、適用の後に再起動させる。
        # tailscaledはnixpkgsのモジュールが同じ設定にしている。
        stopIfChanged = false;
        # tailscale CLIはtailscaledのLocalAPIにUNIXソケット経由で接続するだけで、
        # 実際のプロキシ転送はtailscaled側が行うため、
        # UNIXソケットのみ許可のハードニングまで絞れる。
        # このサンドボックス下でServiceの登録、
        # drainによる停止、
        # 再起動での再advertise、
        # 公開URLへのHTTPSアクセスが通ることをbullet上で確認済み。
        serviceConfig = hardening.unixSocket // {
          # Tailscale Serviceは設定をtailscaledへ永続化してコマンド自体は終了する。
          Type = "oneshot";
          RemainAfterExit = true;
          # 転送先はIPv6で書く。
          # 既定の`::1`は、`tailscale serve`が`127.0.0.1`や`localhost`と同じくローカルの転送先として扱う。
          # `address`にコンテナのアドレスを渡した時は、リモートの転送先になる。
          #
          # `tailscale serve`はリモートの転送先を、
          # tailscaledのソケットがSO_MARKで経路を選べない環境ではエラーにして登録しない。
          # macOSのネットワーク拡張と、
          # `TS_FORCE_LINUX_BIND_TO_DEVICE`やuserspace networkingのLinuxがそれに当たる。
          # このリポジトリのホストはどれもカーネルのTUNで動かしていてSO_MARKが使える。
          # seminarではLocalAPIの`check-so-mark-in-use`が`UseSOMark: true`を返すことを確認済み。
          # tailscaledの接続の送信元はコンテナのvethのホスト側のアドレスになるので、
          # コンテナの中のfirewallはそのアドレスからの接続だけを開ければよい。
          ExecStart =
            if serveCfg.protocol == "tcp" then
              [ (serve "--tcp=${toString serveCfg.port}" "tcp://${target}") ]
            else
              [
                (serve "--https=443" "http://${target}")
                # 80番のHTTPリスナも張り、HTTPSへリダイレクトを返すだけのCaddyへ転送する。
                # 80番はTailscale Serviceの定義側でも開ける必要があり、
                # infra.ncaq.netの`tailscale/service.tf`と`tailscale/access-policy.tf`に`tcp:80`が要る。
                (serve "--http=80" "http://[::1]:${toString cfg.redirectPort}")
              ];
          # endpoint設定は残して、次回起動時にそのまま再advertiseできるようにする。
          ExecStop = serialize "${tailscale}/bin/tailscale serve drain ${serveCfg.service}";
          # ロックファイルを置くためだけに書き込みを許可する。
          ReadWritePaths = [ "/run/lock" ];
        };
      }
    ) cfg.services;

    # Tailscale Serviceの80番へ来たHTTPリクエストをHTTPSへリダイレクトするバックエンド。
    #
    # ブラウザのURL補完やコピーしたリンクからは`http://`で飛ぶことが多いが、
    # ServeにHTTPSのリスナしか無いとTCP接続自体が拒否されて到達できない。
    # `tailscale serve`のターゲットに指定できるのはファイルやディレクトリやURLなどだけで、
    # リダイレクトを返す手段が無いため、転送先として最小のHTTPサーバを用意する。
    #
    # 利用側に別の設定を書かせるとホストを増やした時に忘れて、
    # 80番にTCP接続はできるのに転送先が居ないという実行時にしか出ない壊れ方をするので、
    # このモジュールがServiceと同時に定義する。
    # 公開するServiceが何個あってもリダイレクタの定義は1つに保たれる。
    #
    # Tailscale ServeはバックエンドへHostヘッダをそのまま渡すので、
    # Service名ごとにvhostを分けなくても1つのvhostで全Serviceを賄える。
    # 実際にServe経由のリクエストで`Host: comfyui.border-saurolophus.ts.net`が、
    # そのまま届くことをbullet上で確認済み。
    #
    # ホスト名を書くと自動HTTPSの対象になり(`caddy.nix`の死活監視のエンドポイントと同じ)、
    # ServeからのHTTP転送が失敗するので、ホスト名なしのアドレスにしてHTTPだけで待ち受ける。
    services.caddy = {
      enable = true;
      virtualHosts.":${toString cfg.redirectPort}".extraConfig = ''
        bind [::1]
        # クライアントが送ったHostをそのままリダイレクト先に使うと、
        # tailnet内の任意のプロセスから外部のホストへ誘導できるオープンリダイレクトになる。
        # 正規のService名を起点にしたフィッシングの踏み台にされうるので、
        # このtailnetのMagicDNS名だけを通す。
        # `*`は1ラベルだけにマッチし、Service名はちょうど1ラベルなので過不足なく合う。
        @service host *.${config.local.tailscale.tailnet}
        handle @service {
          # 301ではなく308を返す。
          # 301はリクエストメソッドの保存が保証されず、
          # POSTがGETへ書き換えられてしまう。
          #
          # `{host}`はHostヘッダからポートを除いた値なので、
          # `Host: foo.example:80`で来ても`https://foo.example`になる。
          redir https://{host}{uri} 308
        }
        handle {
          respond "Unknown host" 400
        }
      '';
    };
  };
}
