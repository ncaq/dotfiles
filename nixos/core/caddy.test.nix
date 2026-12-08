# `caddy.nix`がCaddyを有効にした全ホストに効かせる設定を確認します。
#
# systemd-nspawnのコンテナの中で、`caddy.nix`だけを読み込んでCaddyを有効にしたマシンを動かします。
# Caddyを有効にしたホストの全てに同じ設定が入るので、ホストをブートするテストではなくここに置いています。
# 実行するnix-daemonに要る設定は`nix-daemon.nix`に書いてあります。
{ testers, localLib }:
testers.runNixOSTest {
  name = "caddy";

  node.specialArgs.hardening = localLib.hardening;

  containers.machine =
    { pkgs, ... }:
    {
      imports = [ ./caddy.nix ];
      services.caddy.enable = true;
      environment.systemPackages = [ pkgs.curl ];
    };

  testScript = localLib.nixosTestScript.fromFile ./caddy.test.py {
    symbols = [
      "machine"
      "subtest"
    ];
  };
}
