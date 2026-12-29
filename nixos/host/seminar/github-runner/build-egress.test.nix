# Nixのビルドのプロセスの出口を絞る、実機のルール(`build-egress.nix`)が効いていることを確認します。
# 効かなくなると、CIのジョブがホストのnix-daemonにビルドさせて、
# 自宅LANやtailnetやホスト自身へ届くようになりますが、評価とブートは通ったままになります。
#
# ルールの並びではなく、UDPを送れるかという振る舞いを見るので、
# acceptがdropより前へ動いた時にも気付けます。
{
  localLib,
  testers,
  seminar,
}:
let
  inherit (seminar) config;
in
testers.runNixOSTest {
  name = "nix-build-egress";
  extraPythonPackages = localLib.nixosTestScript.supportPackages;

  containers.machine = {
    networking = {
      nftables = {
        enable = true;
        tables.nix-build-egress = {
          inherit (config.networking.nftables.tables.nix-build-egress) family content;
        };
      };
      useHostResolvConf = false;
    };
    services.resolved.enable = true;
    # 実機と同じ版のNixの既定値を読みます。
    nix.package = config.nix.package;
  };

  testScript = localLib.nixosTestScript.fromFile ./build-egress.test.py {
    symbols = [ "machine" ];
  };
}
