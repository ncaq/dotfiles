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

  testScript = # python
    ''
      deploy_root = "${deployRoot}"
      # ジョブのワークフローが書き込む先と同じパスを、モジュールの値から引かずに直に書きます。
      # モジュールの側で名前が変わると、ワークフローが書いても同期されなくなるからです。
      deploy_public = f"{deploy_root}/public"
      deploy_stamp = f"{deploy_root}/deployed"
      cdn_root = "${cdnRoot}"


      def as_runner(command):
          return f"runuser -u ${stagingUser} -- sh -c '{command}'"


      machine.wait_for_unit("multi-user.target")
      machine.wait_for_unit("cdn-ncaq-net-sync.path")

      with subtest("印を更新すると、同期のユーザの所有で写る"):
          machine.succeed(as_runner(
              f"mkdir -p {deploy_public}/sub"
              f" && echo nested > {deploy_public}/sub/b.txt"
              f" && touch {deploy_stamp}"
          ))
          machine.wait_until_succeeds(f"test -f {cdn_root}/sub/b.txt")
          served = machine.succeed(f"stat -c '%U %a' {cdn_root}/sub/b.txt").strip()
          assert served == "cdn-ncaq-net 644", served
          served_body = machine.succeed(f"cat {cdn_root}/sub/b.txt")
          assert served_body == "nested\n", served_body

      with subtest("ジョブはpublic自体を動かせない"):
          machine.fail(as_runner(f"mv {deploy_public} {deploy_public}.moved"))
          machine.fail(as_runner(f"touch {deploy_root}/new-entry"))
    '';
}
