# `socket-activation.nix`が作るproxyの、待ち受けと中継を確認します。
#
# 待ち受けるIPv6とIPv4のloopbackは、片方が消えても評価とブートは通ったまま退行します。
# 実機の宣言がproxyへ繋がっていることは、ブートテストの`test/nixos-boot/script/socket-activation.nix`が見ます。
{ testers, localLib }:
let
  targetAddress = "fd00::2";
  targetPort = "8000";
  # 実際のsocketのポートと重ならない番号にします。
  checkPort = "47000";
in
testers.runNixOSTest {
  name = "container-socket-activation";

  node.specialArgs.hardening = localLib.hardening;

  containers.machine =
    { pkgs, ... }:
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
          port = pkgs.lib.toInt targetPort;
          healthPath = "/";
        };
        config.system.stateVersion = pkgs.lib.trivial.release;
      };
      environment.systemPackages = [
        pkgs.curl
        pkgs.python3
      ];
    };

  testScript =
    { containers, ... }:
    localLib.nixosTestScript.fromFile ./socket-activation.test.py {
      symbols = [
        "machine"
        "subtest"
      ];
      args = {
        target_address = targetAddress;
        target_port = targetPort;
        check_port = checkPort;
        exec_start = containers.machine.systemd.services.demo-proxy.serviceConfig.ExecStart;
      };
    };
}
