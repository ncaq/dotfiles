# `caddy.nix`がCaddyを有効にした全ホストに効かせる設定を確認します。
{ testers, localLib }:
testers.runNixOSTest {
  name = "caddy";
  extraPythonPackages = localLib.nixosTestScript.supportPackages;

  node.specialArgs.hardening = localLib.hardening;

  containers.machine = {
    imports = [ ./caddy.nix ];
    services.caddy.enable = true;
  };

  testScript = localLib.nixosTestScript.fromFile ./caddy.test.py {
    symbols = [
      "machine"
      "subtest"
    ];
  };
}
