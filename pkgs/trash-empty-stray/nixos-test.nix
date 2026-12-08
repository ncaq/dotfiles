# 探して見つけたゴミ箱が、所有者の権限で掃除されることを確認します。
#
# `trash-empty-stray.service`はrootで動き、ユーザが好きに作れる場所からゴミ箱を探します。
# rootのまま掃除すると、ゴミ箱の中身を細工したユーザに、自分では消せないものを消させられます。
# 所有者の権限へ落とす処理が外れても、ビルドは通り、掃除も今まで通り動いて見えます。
#
# 何がどう掃除されるかは、パッケージのsandwichのテスト(`test/`)に書いてあります。
# そのうち権限を落とす場面と、別のデバイスをマウントする場面は、rootでないと作れません。
# ビルドの時のテストは一般ユーザとして走るので、そこでは保留になります。
# ここではrootとして走れる環境だけを用意して、同じテストの実行ファイルを走らせます。
# `--require-root`を付けるので、rootとして走れていなければ保留ではなく失敗になります。
#
# systemd-nspawnのコンテナを使います。
# カーネルや起動の過程には関わらないテストなので、QEMUのVMより起動が速いコンテナにしています。
# 実行するnix-daemonに要る設定は`nixos/core/nix-daemon.nix`に書いてあります。
#
# sandwichのテストはコマンドを直に呼ぶので、`module.nix`のユニットの権限の絞り込みを通りません。
# 絞り込みが強すぎてuidを変えられなくなっていないことは、実際のユニットを動かして見ます。
#
# - 一般ユーザのゴミ箱の期限切れのエントリが消える。uidを変えられなければユニットが失敗する
# - 一般ユーザのゴミ箱にある、rootにしか消せない中身を持つ期限切れのエントリが残る。
#   ユニットを通しても権限が落ちている
# - 一般ユーザのディレクトリにある、rootが所有するゴミ箱が掃除される
{ localLib, testers }:
let
  user = "alice";
  # sandwichのテストがゴミ箱の所有者にするuid。`test/Privilege.hs`の`ordinaryUser`と揃えます。
  # このuidのユーザが居ることで、主グループを引ける所有者の場合を確かめられます。
  uid = 1000;
  base = "/home/${user}/trash-empty-stray-test";
  # どんな保持日数でも期限切れになる昔。
  expired = "2000-01-01T00:00:00";
in
testers.runNixOSTest {
  name = "trash-empty-stray";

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
