# `socket-activation.nix`が作るproxyの、待ち受けと中継と、コンテナの起動を確認します。
#
# 待ち受けるIPv6とIPv4のloopbackや、proxyとコンテナの依存関係は、
# 片方が欠けても評価とブートは通ったまま退行します。
# 実機で他のユニットとポートが衝突していないことは、ブートテストの`loopback-listen`が見ます。
{ testers, localLib }:
let
  targetAddress = "fd00::2";
  port = 8000;
in
testers.runNixOSTest {
  name = "container-socket-activation";
  extraPythonPackages = localLib.nixosTestScript.supportPackages;

  node.specialArgs.hardening = localLib.hardening;

  containers.machine =
    { lib, pkgs, ... }:
    {
      imports = [
        ./socket-activation.nix
        ./socket-proxyd.nix
      ];
      containers.demo = {
        privateNetwork = true;
        hostAddress6 = "fd00::1";
        localAddress6 = targetAddress;
        local.socketActivation = {
          label = "Demo";
          inherit port;
          healthPath = "/";
        };
        config.system.stateVersion = lib.trivial.release;
      };
      systemd.services = {
        # テストのマシンの中でさらにコンテナを起動することはできず、
        # 見たいのもユニット同士の関係だけなので、
        # コンテナのユニットの中身をHTTPサーバに差し替えます。
        # コンテナ側のアドレスはloopbackに付けます。
        "container@demo" = {
          # 短い間に何度も起動し直すので、起動の回数の制限を外します。
          # 下のproxyもコンテナと一緒に起動し直すので、同じようにします。
          startLimitIntervalSec = lib.mkForce 0;
          serviceConfig = lib.mkForce {
            ExecStart = pkgs.writeShellScript "demo-container" ''
              ${lib.getExe' pkgs.iproute2 "ip"} -6 addr replace ${targetAddress}/128 dev lo nodad
              mkdir -p /run/demo
              echo ok > /run/demo/index.html
              exec ${lib.getExe pkgs.python3} -m http.server \
                --bind ${targetAddress} --directory /run/demo ${toString port}
            '';
            # nixpkgsのコンテナのユニットと同じ方針です。
            Restart = "on-failure";
          };
        };
        demo-proxy.startLimitIntervalSec = 0;
      };
    };

  testScript = localLib.nixosTestScript.fromFile ./socket-activation.test.py {
    symbols = [
      "machine"
      "subtest"
    ];
    args = { inherit port; };
  };
}
