# Nixのビルドのプロセスの出口を絞る、実機のルール(`build-egress.nix`)が効いていることを確認します。
# 効かなくなると、CIのジョブがホストのnix-daemonにビルドさせて、
# 自宅LANやtailnetやホスト自身へ届くようになりますが、評価とブートは通ったままになります。
#
# ルールの並びではなく、UDPを送れるかという振る舞いを見るので、
# acceptがdropより前へ動いた時にも気付けます。
{
  lib,
  localLib,
  testers,
  seminar,
}:
let
  inherit (seminar) config;
  table = config.networking.nftables.tables.nix-build-egress;
  uids = config.local.nixBuildUids;
  rangeOf = { first, last }: "skuid ${toString first}-${toString last} ";

  # 実機でビルドに使うUIDは、テストのマシンのユーザ名前空間には割り当てられていません。
  # 範囲だけを、テストのマシンにあるUIDへ置き換えます。
  testUids = {
    first = 2000;
    last = 2031;
  };
  content = lib.replaceStrings [ (rangeOf uids) ] [ (rangeOf testUids) ] table.content;

  routes = [
    "192.168.250.0/24"
    "198.51.100.0/24"
    "fd00:dead:beef::/64"
    "2001:db8:250::/64"
    "224.0.0.0/4"
    "255.255.255.255/32"
  ];
  dropped = {
    "host itself" = "127.0.0.1";
    "private network" = "192.168.250.1";
    "unique local address" = "fd00:dead:beef::1";
    "global IPv6 address on the same link" = "2001:db8:250::1";
    # マルチキャストとブロードキャストは、ルータを越えずに自宅LANのセグメントへ届きます。
    # ホスト自身のアドレスでもプライベートな範囲でもないので、
    # 宛先の種類が`broadcast`か`multicast`であることで落とします。
    "mDNS multicast" = "224.0.0.251";
    "SSDP multicast" = "239.255.255.250";
    "limited broadcast" = "255.255.255.255";
  };
  # `198.51.100.0/24`は文書用の、プライベートでない範囲です。
  # IPv6の宛先は、`.py`で足すルータ越しの経路の先にあります。
  # IPv6を基本にしているので、IPv6が丸ごと落ちると取得のほとんどが止まります。
  accepted = {
    "internet" = "198.51.100.1";
    "internet (IPv6)" = "2001:db8:ffff::1";
  };
in
assert lib.assertMsg (content != table.content) "ビルドのUIDの範囲で絞るルールが見付かりません: ${table.content}";
testers.runNixOSTest {
  name = "nix-build-egress";
  extraPythonPackages = localLib.nixosTestScript.supportPackages;

  containers.machine = {
    networking = {
      nftables = {
        enable = true;
        tables.nix-build-egress = {
          inherit (table) family;
          inherit content;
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
    args = {
      build_uid = testUids.first;
      real_uids = uids;
      inherit routes;
      dropped = lib.attrValues dropped;
      accepted = lib.attrValues accepted;
    };
  };
}
