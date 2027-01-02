/**
  NixOS Containerの中のサービスを、
  ホスト側のsocketへの初回アクセスで起動するproxyを、
  `containers.<name>.local.socketActivation`の宣言から生成する。

  対象ごとにコンテナ名と表示名とポートと疎通確認パスしか違わないため、
  それぞれに同じ形の定義を書くと片方だけ直した差分が残りやすい。

  ```nix
  containers.ollama.local.socketActivation = {
    label = "Ollama";
    port = 11434;
    healthPath = "/api/tags";
  };
  ```

  宣言したコンテナはブート時には起動しない。
  `<name>-proxy.socket`がホストのloopbackで待ち受けて、
  最初の接続で`<name>-proxy.service`がコンテナを起動して中継する。
  転送先はコンテナ側のIPv6アドレス。

  アイドル時の自動停止は誤爆が怖いので設定しない。
  停止したい時は手動で`systemctl stop container@<name>.service`する。
*/
{
  lib,
  pkgs,
  config,
  proxyTargetAddress,
  socketProxyd,
  ...
}:
let
  activated = lib.filterAttrs (_: c: c.local.socketActivation != null) config.containers;
  proxyOf =
    name: container:
    let
      inherit (container.local.socketActivation) label port healthPath;
      address = proxyTargetAddress {
        containerName = name;
        optionName = "socketActivation";
      };
      containerService = "container@${name}.service";
    in
    {
      services."${name}-proxy" = {
        description = "systemd-socket-proxyd for on-demand ${label} activation";
        # `requires`では、コンテナの中の`poweroff`のようにコンテナが自分で止まった時に、このserviceだけが残る。
        # 残ったserviceが接続を受け取り続けるので、ソケットがこのserviceを起動し直さず、コンテナも起動しない。
        bindsTo = [ containerService ];
        after = [ containerService ];
        # `socket-forward.nix`と違って、`stopIfChanged`は既定のままにする。
        # オンデマンドで使うものなので、構成の切り替えの間に入口が止まっていても困らない。
        # 既定ならソケットも一緒に起動し直されて、ソケットの定義の変更もそのまま反映される。

        # コンテナのready通知より後にサービスがlistenを開始するため、疎通まで待つ。
        preStart = ''
          until ${lib.getExe pkgs.curl} --fail --silent --output /dev/null "http://[${address}]:${toString port}${healthPath}"; do
            ${pkgs.coreutils}/bin/sleep 1
          done
        '';
        serviceConfig = socketProxyd { inherit address port; } // {
          # 初回のDB migrationや埋め込みモデル取得を許容しつつ、疎通待ちに上限を設ける。
          TimeoutStartSec = "5min";
          # 恒久的に起動できない状態で1秒間隔の再試行を繰り返さないよう、
          # nixpkgsの`ollama-model-loader`と同じ指数バックオフを使う。
          Restart = "on-failure";
          RestartSec = "1s";
          RestartMaxDelaySec = "2h";
          RestartSteps = 10;
        };
      };
      sockets."${name}-proxy" = {
        description = "Socket for on-demand ${label} activation";
        # このリポジトリの中から繋ぐものは、Tailscale Serveが`[::1]`を、各ラッパが`localhost`を指す。
        # 127.0.0.1でも待ち受けるのは、
        # OllamaやComfyUIを叩く外部のツールの多くが既定の接続先を`127.0.0.1`で持っていて、
        # 設定せずに使うとIPv4のloopbackへ繋ぎに来るため。
        listenStreams = [
          "[::1]:${toString port}"
          "127.0.0.1:${toString port}"
        ];
        wantedBy = [ "sockets.target" ];
      };
    };
in
{
  options.containers = lib.mkOption {
    type = lib.types.attrsOf (
      lib.types.submodule (
        { config, ... }:
        {
          options.local.socketActivation = lib.mkOption {
            type = lib.types.nullOr (
              lib.types.submodule {
                options = {
                  label = lib.mkOption {
                    type = lib.types.str;
                    description = "ユニットのdescriptionに出る人間向けの表示名。";
                  };
                  port = lib.mkOption {
                    type = lib.types.port;
                    description = "コンテナ側とホスト側で共通のポート番号。";
                  };
                  healthPath = lib.mkOption {
                    type = lib.types.str;
                    description = "疎通確認に叩くHTTPのパス。";
                  };
                };
              }
            );
            default = null;
            description = ''
              ホスト側のsocketへの初回アクセスでコンテナを起動するproxyの定義。
              `null`ならproxyを作らない。
            '';
          };

          # `template.nix`の既定値より強く、個々のコンテナの宣言よりは弱くする。
          config.autoStart = lib.mkIf (config.local.socketActivation != null) (lib.mkOverride 900 false);
        }
      )
    );
  };

  config = {
    systemd = lib.mkMerge (lib.mapAttrsToList proxyOf activated);

    # 上の既定値は、`template.nix`の既定値と個々のコンテナの宣言との優先度の組み合わせで決まる。
    # どれかを書き換えると、GPUを掴むコンテナがブートの時に起動するようになる。
    assertions = lib.mapAttrsToList (name: container: {
      assertion = !container.autoStart;
      message = "containers.${name}: `local.socketActivation`で起動するコンテナが、`autoStart`でブートの時にも起動します";
    }) activated;
  };
}
