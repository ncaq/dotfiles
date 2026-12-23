# bulletのGC rootの更新の本体(`nixos/host/seminar/nix-gc-root-bullet.nix`)の出口を絞る仕組みが、
# 実際に繋がっていることを確認します。
# 本体の動的なユーザのUIDは、systemdの`NFTSet`が起動した時にnftablesの集合へ入れます。
# systemdは受け付けない`NFTSet`を警告だけ出して無視し、集合の操作の失敗も無視するので、
# 繋がりが切れても本体は絞られないまま静かに動きます。
# テーブル名にハイフンを含めると、実際にそうなります。
#
# どの宛先を落とすかのルールの中身は、同じルールを使うNixのビルドのテスト(`build-egress.nix`)が見ます。
# ここでは本体のUIDがそのルールへ回ることだけを見ます。
{
  lib,
  pkgs,
  config,
  ...
}:
let
  service = config.systemd.services.nix-gc-root-bullet or null;
  nft = lib.getExe' pkgs.nftables "nft";
  ip = lib.getExe' pkgs.iproute2 "ip";
  udpProbe = pkgs.writers.writePython3 "udp-probe" { } (
    builtins.readFile ./build-egress.udp-probe.py
  );
in
if service == null then
  null
else
  let
    nftSet = service.serviceConfig.NFTSet;
    # `user:<family>:<table>:<set>`の形です。
    parts = lib.splitString ":" nftSet;
  in
  assert lib.length parts == 4 && lib.head parts == "user";
  {
    inherit nft ip;
    udp_probe = udpProbe;
    sleep = lib.getExe' pkgs.coreutils "sleep";
    unit = "nix-gc-root-bullet.service";
    nft_set = nftSet;
    family = lib.elemAt parts 1;
    table = lib.elemAt parts 2;
    users_set = lib.elemAt parts 3;
    dropped = "127.0.0.1";
    accepted = "198.51.100.1";
    accepted_route = "198.51.100.0/24";
  }
