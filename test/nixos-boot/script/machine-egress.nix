# コンテナとmicroVMからの転送の許可リスト(`nixos/isolate/machine-egress.nix`)が、
# 実際に読み込まれていて、宣言した通りの形になっていることを確認します。
# この境界はテーブルが消えても残りのルールセットは問題なく読み込まれるので静かに消えます。
#
# 発火条件は守りたいもの(出口を絞るべきマシンがある)にして、
# 守り方(テーブルの有無)には連動させません。
# テーブル名は設定から直接参照するので、
# テーブルが消えればこの検査ごと消えるのではなく、
# 属性が無いという評価エラーで止まります。
#
# 独立したベースチェインなので他のチェインとの並び順は関係ありません。
# 代わりに以下を見ます。
#
# - NATが転送を通すインタフェースからのパケットが許可リストのチェインへ飛ぶこと
# - `internet`から除く集合に、LANとDNAT後のコンテナを含む`192.168.0.0/16`とtailnetの範囲が入っていること
# - IPv6で`internet`から除く集合に、tailnetと他のコンテナを含むULA全体とリンクローカルが入っていること
# - 各マシンのacceptが宣言した宛先の数だけあり、`internet`はIPv4とIPv6の1つずつで除く集合の否定で書かれていること
# - `lan`を宣言していないマシンのIPv6の`internet`は、nexthopがルータのものだけを通すこと。
#   条件が外れると、自宅LANの機器のグローバルなアドレスへ黙って届くようになります
# - `lan`を宣言したマシンは、宣言したIPv4のサブネットへのacceptが1つ増えて、
#   IPv6の`internet`のルールからnexthopの条件が外れていること
# - 宣言した宛先はIPv6の`ip6 daddr`で許されていること。
#   マシン同士はIPv6で繋ぐので、`ip daddr`に戻ると宛先へ届かなくなります。
#   宛先の型は省略しない書き方や大文字も受け付け、nftは省略した小文字で出力するので、
#   文字列ではなくアドレスの値として比べます
# - 各マシンのルールの末尾と、チェイン全体の末尾がdropであること
{
  lib,
  pkgs,
  config,
  ...
}:
let
  nft = lib.getExe' pkgs.nftables "nft";
  machineEgress = config.local.machineEgress or { };
in
if machineEgress == { } then
  null
else
  {
    inherit nft;
    egress_table = config.networking.nftables.tables.machine-egress.name;
    tailscale_ipv4_range = config.local.tailscale.ipv4Range;
    machines = map (m: {
      inherit (m) interface internet lan;
      destinations = map (d: d.address) m.destinations;
    }) (lib.attrValues machineEgress);
  }
