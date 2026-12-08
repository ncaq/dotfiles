# 自宅LANのインタフェースへ開けている許可が、
# 全て送信元アドレスでも絞られていることを確認します。
# LANのインタフェースにはグローバルIPv6アドレスも付いているので、
# インタフェース単位の許可はインターネットからも届く経路を塞げません。
# `nixos/server/ssh.nix`と`nixos/host/seminar/samba.nix`は送信元で絞っていますが、
# `networking.firewall.interfaces.<lan>`への代入が戻っても、
# `ip6 saddr fe80::/10`が外れても、評価とブートは通ったまま退行します。
#
# 実機のルールセットを見るので、
# どのモジュールがどの形で書いたかに依存せず、
# LANのインタフェースへ開けた全てのルールをまとめて守れます。
# 発火条件は守りたいもの(`local.lan`を宣言しているホスト)基準にします。
#
# ssh/moshの許可はtailnet側と同じポートの組から来るので、
# IPv4のLANのサブネットとIPv6のリンクローカルの両方の形で存在することも見ます。
{
  lib,
  pkgs,
  config,
  ...
}:
let
  nft = lib.getExe' pkgs.nftables "nft";
  lan = config.local.lan or null;
in
if lan == null then
  null
else
  {
    inherit nft;
    lan_interface = lan.interface;
    lan_ipv4_subnet = lan.ipv4Subnet;
    ssh_ports = map toString config.local.ssh.firewallRule.allowedTCPPorts;
  }
