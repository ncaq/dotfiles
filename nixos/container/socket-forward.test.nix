# `socket-forward.nix`が作るsocketが、コンテナに従って待ち受けたり止まったりすることを確認します。
#
# socketとコンテナの依存関係は、片方が欠けても評価とブートは通り、中継もできたまま退行します。
# 実機のsocketがtailnetからだけ繋がることは、`nixos/host/seminar/tailnet-only-proxy.test.nix`が見ます。
{ testers, localLib }:
let
  targetAddress = "fd00::2";
  port = 8000;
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
      ];
      containers.demo = {
        # 切ると`restartIfChanged`も切れて、構成の切り替えがコンテナを止めなくなります。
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
          # 他のコンテナの停止に時間がかかって、構成の切り替えが止める段階に留まるのを真似ます。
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
      specialisation.new.configuration.systemd.services = {
        "container@demo".environment.VERSION = lib.mkForce "new";
        slow-stop.environment.VERSION = lib.mkForce "new";
      };
    };

  testScript = localLib.nixosTestScript.fromFile ./socket-forward.test.py {
    symbols = [
      "machine"
      "subtest"
    ];
    args = {
      url = "http://[::1]:${toString port}/";
      release_file = releaseFile;
    };
  };
}
