# `socket-forward.nix`が作るsocketが、コンテナに従って待ち受けたり止まったりすることを確認します。
#
# socketとコンテナの依存関係は、片方が欠けても評価とブートは通り、中継もできたまま退行します。
# 実機のsocketがtailnetからだけ繋がることは、`nixos/host/seminar/tailnet-only-proxy.test.nix`が見ます。
#
# 構成の切り替えで、コンテナが他のユニットの停止に巻き込まれずに動き続けること(`switch.nix`)も、
# 中継の先が古い定義か新しい定義かで確かめます。
{ testers, localLib }:
let
  targetAddress = "fd00::2";
  port = 8000;
  # 待ち受けだけを変えた構成のポートです。
  movedPort = 8001;
  # 停止の途中で待たせているユニットを、テストから先へ進めるためのファイルです。
  releaseFile = "/run/release-slow-stop";
in
testers.runNixOSTest {
  name = "container-socket-forward";
  extraPythonPackages = localLib.nixosTestScript.supportPackages;

  node.specialArgs.hardening = localLib.hardening;

  # 構成の切り替えはSUIDのラッパを作り直すので、
  # Nixのビルドのサンドボックスの中で動くsystemd-nspawnのコンテナではできません。
  nodes.machine =
    { lib, pkgs, ... }:
    {
      imports = [
        ./socket-forward.nix
        ./socket-proxyd.nix
        ./switch.nix
      ];
      containers.demo = {
        # 切ると`restartIfChanged`も切れて、構成の切り替えがコンテナを再起動しなくなります。
        autoStart = true;
        privateNetwork = true;
        hostAddress6 = "fd00::1";
        localAddress6 = targetAddress;
        local.socketForward.http = { inherit port; };
        config.system.stateVersion = lib.trivial.release;
      };
      systemd = {
        services = {
          # 見たいのはユニット同士の関係だけなので、コンテナは起動せずに、
          # コンテナのユニットの中身を、自分の版を返すHTTPサーバに差し替えます。
          # コンテナ側のアドレスはloopbackに付けます。
          "container@demo" = {
            # 短い間に何度も起動し直すので、起動の回数の制限を外します。
            # 下のproxyもコンテナと一緒に起動し直すので、同じようにします。
            startLimitIntervalSec = lib.mkForce 0;
            requires = [ "demo-setup.service" ];
            after = [ "demo-setup.service" ];
            environment.VERSION = "old";
            serviceConfig = lib.mkForce {
              ExecStart = pkgs.writeShellScript "demo-container" ''
                ${lib.getExe' pkgs.iproute2 "ip"} -6 addr replace ${targetAddress}/128 dev lo nodad
                mkdir -p "/run/demo/$VERSION"
                echo "$VERSION" > "/run/demo/$VERSION/index.html"
                exec ${lib.getExe pkgs.python3} -m http.server \
                  --bind ${targetAddress} --directory "/run/demo/$VERSION" ${toString port}
              '';
              # nixpkgsのコンテナのユニットと同じ方針です。
              Restart = "on-failure";
            };
          };
          demo-http-proxy.startLimitIntervalSec = 0;
          # コンテナが必要とするサービスも、コンテナと一緒に変わります。
          demo-setup = {
            environment.VERSION = "old";
            stopIfChanged = false;
            serviceConfig = {
              Type = "oneshot";
              RemainAfterExit = true;
              ExecStart = lib.getExe' pkgs.coreutils "true";
            };
          };
          # 他のユニットの停止に時間がかかって、構成の切り替えが止める段階に留まるのを真似ます。
          slow-stop = {
            wantedBy = [ "multi-user.target" ];
            environment.VERSION = "old";
            serviceConfig = {
              Type = "oneshot";
              RemainAfterExit = true;
              ExecStart = lib.getExe' pkgs.coreutils "true";
            };
            preStop = ''
              until [ -e ${releaseFile} ]; do
                sleep 0.1
              done
            '';
          };
        };
        # 差し替えたHTTPサーバは同じネットワーク名前空間で待ち受けるので、
        # 全てのアドレスで待ち受けるとポートが衝突します。
        sockets.demo-http-proxy.listenStreams = lib.mkForce [ "[::1]:${toString port}" ];
      };
      environment.systemPackages = [ pkgs.curl ];
      system.switch.enable = true;
      specialisation = {
        new.configuration.systemd.services =
          lib.genAttrs
            [
              "container@demo"
              "demo-http-proxy"
              "demo-setup"
              "slow-stop"
            ]
            (_: {
              environment.VERSION = lib.mkForce "new";
            });
        # 上の`mkForce`より優先させます。
        moved.configuration.systemd.sockets.demo-http-proxy.listenStreams = lib.mkOverride 40 [
          "[::1]:${toString movedPort}"
        ];
      };
    };

  testScript = localLib.nixosTestScript.fromFile ./socket-forward.test.py {
    symbols = [
      "machine"
      "subtest"
    ];
    args = {
      url = "http://[::1]:${toString port}/";
      moved_url = "http://[::1]:${toString movedPort}/";
      release_file = releaseFile;
    };
  };
}
