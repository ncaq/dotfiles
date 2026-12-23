# `caddy.nix`がCaddyを有効にした全ホストに効かせる設定を確認します。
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
