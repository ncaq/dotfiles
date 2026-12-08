# ジョブが書くステージングから配信ディレクトリへ写す同期(`module.nix`)を確認します。
# 同期を起動する仕組みやディレクトリの所有者が崩れても、評価とブートは通ったまま退行します。
#
# 何を写して何を捨てるかはコマンドだけで決まるので、パッケージのテスト(`package.nix`の`tests.command-*`)が見ています。
# ここで見るのは、ユニットとディレクトリの側で決まることだけです。
#
# systemd-nspawnのコンテナの中で`module.nix`の実際のユニットを、その隔離のまま動かして確かめます。
# ホストの構成には依らないので、ホストをブートするテストではなくここに置いています。
# 写したファイルをコンテナの中のCaddyが配信することは、seminarのブートテストで見ています。
# 実行するnix-daemonに要る設定は`nixos/core/nix-daemon.nix`に書いてあります。
#
# 以下を見ます。
#
# - 印を更新すると、path unitが同期を起動すること
# - 隔離の中でも同期が通り、写したファイルが同期のユーザの所有になること
# - ジョブのユーザがステージングの`public`自体を動かせないこと。
#   動かせると、`public`をリンクへ差し替えて同期を止められる
{ localLib, testers }:
let
  stagingUser = "runner";
  cdnRoot = "/srv/cdn";
  deployRoot = "/srv/cdn-deploy";
in
testers.runNixOSTest {
  name = "cdn-ncaq-net-sync";

  node.specialArgs.hardening = localLib.hardening;

  containers.machine = {
    imports = [ ./module.nix ];
    services.cdn-ncaq-net-sync = {
      enable = true;
      inherit cdnRoot deployRoot stagingUser;
    };
    users = {
      users.${stagingUser} = {
        isSystemUser = true;
        group = stagingUser;
      };
      groups.${stagingUser} = { };
    };
  };

  testScript = localLib.nixosTestScript.fromFile ./nixos-test.py {
    symbols = [
      "machine"
      "subtest"
    ];
    args = {
      deploy_root = deployRoot;
      cdn_root = cdnRoot;
      staging_user = stagingUser;
    };
  };
}
