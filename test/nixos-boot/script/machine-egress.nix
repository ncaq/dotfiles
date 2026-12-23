# コンテナとmicroVMからの転送の許可リスト(`nixos/isolate/machine-egress.nix`)が、
# 実際に読み込まれていて、宣言した通りの形になっていることを確認します。
# この境界はテーブルが消えても残りのルールセットは問題なく読み込まれるので静かに消えます。
#
# 独立したベースチェインなので、他のチェインとの並び順は見ません。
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
