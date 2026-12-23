# Nixのビルドのプロセスの出口を絞るルール(`nixos/host/seminar/github-runner/build-egress.nix`)が、
# 実際に読み込まれていて、効いていることを確認します。
# テーブルが消えても残りのルールセットは問題なく読み込まれるので、この境界は静かに消えます。
# 消えると、CIのジョブがホストのnix-daemonにビルドさせて、
# 自宅LANやtailnetやホスト自身へ届くようになります。
#
# ルールの並びではなく、UDPを送れるかという振る舞いを見るので、
# acceptがdropより前へ動いた時にも気付けます。
{
  lib,
  pkgs,
  config,
  ...
}:
let
  nft = lib.getExe' pkgs.nftables "nft";
  ip = lib.getExe' pkgs.iproute2 "ip";
  setpriv = lib.getExe' pkgs.util-linux "setpriv";
  uids = config.local.nixBuildUids or null;
  udpProbe = pkgs.writers.writePython3 "udp-probe" { } (
    builtins.readFile ./build-egress.udp-probe.py
  );
  routes = [
    "192.168.250.0/24"
    "198.51.100.0/24"
    "fd00:dead:beef::/64"
    "2001:db8::/64"
    "224.0.0.0/4"
    "255.255.255.255/32"
  ];
  dropped = {
    "host itself" = "127.0.0.1";
    "private network" = "192.168.250.1";
    "unique local address" = "fd00:dead:beef::1";
    "global IPv6 address on the same link" = "2001:db8::1";
    # マルチキャストとブロードキャストは、ルータを越えずに自宅LANのセグメントへ届きます。
    # ホスト自身のアドレスでもプライベートな範囲でもないので、
    # 宛先の種類が`broadcast`か`multicast`であることで落とします。
    "mDNS multicast" = "224.0.0.251";
    "SSDP multicast" = "239.255.255.250";
    "limited broadcast" = "255.255.255.255";
  };
  # `198.51.100.0/24`は文書用の、プライベートでない範囲です。
  # IPv6の宛先は、`.py`で`dummy`のインタフェースへ足す、ルータ越しの経路の先にあります。
  # IPv6を基本にしているので、IPv6が丸ごと落ちると取得のほとんどが止まります。
  accepted = {
    "internet" = "198.51.100.1";
    "internet (IPv6)" = "2001:db8:ffff::1";
  };
in
if uids == null then
  null
else
  {
    inherit
      nft
      ip
      setpriv
      routes
      ;
    udp_probe = udpProbe;
    build_table = config.networking.nftables.tables.nix-build-egress.name;
    first_uid = uids.first;
    last_uid = uids.last;
    dropped = lib.attrValues dropped;
    accepted = lib.attrValues accepted;
  }
