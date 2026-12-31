# 探して見つけたゴミ箱が、所有者の権限で掃除されることを確認します。
# 所有者の権限へ落とす処理が外れても、ビルドは通り、掃除も普段通り動いて見えるからです。
#
# パッケージのsandwichのテスト(`test/`)のうち、
# 権限を落とす場面と別のデバイスをマウントする場面はrootでないと作れないので、ここで走らせます。
{ localLib, testers }:
let
  user = "alice";
  # sandwichのテストがゴミ箱の所有者にするuid。`test/Privilege.hs`の`ordinaryUser`と揃えます。
  # このuidのユーザが居ることで、主グループを引ける所有者の場合を確かめられます。
  uid = 1000;
  base = "/home/${user}/trash-empty-stray-test";
  expired = "2000-01-01T00:00:00";
in
testers.runNixOSTest {
  name = "trash-empty-stray";
  extraPythonPackages = localLib.nixosTestScript.supportPackages;

  node.specialArgs.hardening = localLib.hardening;

  containers.machine =
    { pkgs, ... }:
    {
      imports = [ ./module.nix ];
      services.trash-empty = {
        enable = true;
        retentionDays = 7;
        stray.roots = [ "/home" ];
      };
      users.users.${user} = {
        isNormalUser = true;
        inherit uid;
      };
      # sandwichのテストが呼ぶコマンド。
      # `setpriv`と`mount`を持つutil-linuxは、NixOSが既定で入れています。
      environment.systemPackages = [
        pkgs.trash-cli
        pkgs.trash-empty-stray
        pkgs.trash-empty-stray.testSuite
      ];
    };

  testScript = localLib.nixosTestScript.fromFile ./nixos-test.py {
    symbols = [
      "machine"
      "subtest"
    ];
    args = {
      inherit
        user
        uid
        base
        expired
        ;
    };
  };
}
