# bulletのGC rootの更新の本体(`nixos/host/seminar/nix-gc-root-bullet.nix`)の出口を絞る仕組みが、
# 実際に繋がっていることを確認します。
# 本体の動的なユーザのUIDは、systemdの`NFTSet`が起動した時にnftablesの集合へ入れます。
# systemdは受け付けない`NFTSet`を警告だけ出して無視し、集合の操作の失敗も無視するので、
# 繋がりが切れても本体は絞られないまま静かに動きます。
# 実際に、テーブル名にハイフンを含めた時はそうなっていました。
#
# 以下を見ます。
#
# - systemdが本体の`NFTSet`を受け付けていること
# - 同じ`NFTSet`と`DynamicUser`を持つユニットの実行中は集合にUIDが入り、止めると外れること
# - そのユニットのプロセスは、ホスト自身へは送れず、
#   インターネットに当たる宛先とsystemd-resolvedのスタブへは送れること
#
# どの宛先を落とすかのルールの中身は、同じルールを使うNixのビルドのテスト(`build-egress.nix`)が見ます。
# ここでは本体のUIDがそのルールへ回ることだけを見ます。
# 本体そのものはGitHubへ繋ぐので、ネットワークに繋がっていないテストVMでは起動しません。
#
# 本体を持たないホストでは何もしません。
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
  # UDPを1つ送って、送れたら`sent`を、失敗したらerrnoの名前を出します。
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
    # 落とすはずの宛先と、送れるはずの宛先。
    # `198.51.100.0/24`は文書用の、プライベートでない範囲です。
    dropped = "127.0.0.1";
    accepted = "198.51.100.1";
    accepted_route = "198.51.100.0/24";
  }
