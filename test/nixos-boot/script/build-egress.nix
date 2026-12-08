# Nixのビルドのプロセスの出口を絞るルール(`nixos/host/seminar/github-runner/build-egress.nix`)が、
# 実際に読み込まれていて、効いていることを確認します。
# テーブルが消えても残りのルールセットは問題なく読み込まれるので、この境界は静かに消えます。
# 消えると、CIのジョブがホストのnix-daemonにビルドさせて、
# 自宅LANやtailnetやホスト自身へ届くようになります。
#
# 以下を見ます。
#
# - 絞っているUIDの範囲が、実機のNixがビルドへ割り当てる範囲と同じであること。
#   範囲はNixの既定値を写しているので、Nixが既定値を変えると何にも一致しなくなります
# - その範囲のUIDのプロセスが、落とすはずの宛先へ送れないこと。
#   IPv4のマルチキャストとブロードキャストも含みます。
#   ホスト自身のアドレスでもプライベートな範囲でもないので、
#   宛先の種類が`broadcast`か`multicast`であることで落とします
# - その範囲のUIDのプロセスが、IPv4とIPv6のインターネットに当たる宛先と、
#   systemd-resolvedのスタブへは送れること。
#   IPv6を基本にしているので、IPv6が丸ごと落ちると取得のほとんどが止まります。
#   スタブが塞がると、fixed-output derivationが名前を引けなくなります
# - rootは落とすはずの宛先へ送れること。UIDで絞っていることを確かめます
#
# 送れるかは、UDPを1つ送った結果で見ます。
# outputのフックで落ちたUDPは、送信が`EPERM`で失敗するので、届く相手が居なくても見分けられます。
# ルールの並びではなく振る舞いを見るので、
# acceptがdropより前へ動いた時にも気付けます。
#
# 経路が無い宛先は、ルールに届く前に`ENETUNREACH`で失敗します。
# テストVMはネットワークに繋がっていないので、確かめる宛先への経路を`lo`へ足します。
# 同じリンクにあるグローバルなIPv6アドレスは、nexthopがその宛先自身になるので、
# `lo`への経路でも、自宅LANの機器を落とすルールに当たります。
#
# オプションを持たないホストでは何もしません。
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
  # UDPを1つ送って、送れたら`sent`を、失敗したらerrnoの名前を出します。
  udpProbe = pkgs.writers.writePython3 "udp-probe" { } (
    builtins.readFile ./build-egress.udp-probe.py
  );
  # テストVMの中で`lo`へ足す経路。確かめる宛先を含みます。
  routes = [
    "192.168.250.0/24"
    "198.51.100.0/24"
    "fd00:dead:beef::/64"
    "2001:db8::/64"
    "224.0.0.0/4"
    "255.255.255.255/32"
  ];
  # ビルドのUIDから送れないはずの宛先。
  dropped = {
    "host itself" = "127.0.0.1";
    "private network" = "192.168.250.1";
    "unique local address" = "fd00:dead:beef::1";
    "global IPv6 address on the same link" = "2001:db8::1";
    # マルチキャストとブロードキャストは、ルータを越えずに自宅LANのセグメントへ届きます。
    "mDNS multicast" = "224.0.0.251";
    "SSDP multicast" = "239.255.255.250";
    "limited broadcast" = "255.255.255.255";
  };
  # ビルドのUIDから送れるはずの宛先。`198.51.100.0/24`は文書用の、プライベートでない範囲です。
  # IPv6の宛先は、下で`dummy`のインタフェースへ足す、ルータ越しの経路の先にあります。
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
