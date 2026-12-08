# cdn.ncaq.netのランナのジョブが書いたファイルを、
# Cloudflare Tunnelの転送先にしているコンテナの中のCaddyが配信することを確認します。
# コンテナのbind mountやCaddyの設定やハードニングが崩れると、
# ホストの同期は通ったまま配信だけが失敗します。
# テストVMでもコンテナは実機と同じ`privateUsers = "pick"`で動きます(`test/nixos-boot/vm/container.nix`)。
#
# 同期がリンクを捨てることや隔離は、同期のパッケージのテスト(`pkgs/cdn-ncaq-net-sync`)で見ています。
# ここで見るのは、実機の置き場所とユーザで、ステージングから配信までが繋がっていることです。
#
# `nixos/host/seminar/cdn.nix`をimportしていないホストにはオプション自体が生えないので、
# `or`で無いものとして扱います。
{
  lib,
  pkgs,
  config,
  ...
}:
let
  cdnSync = config.services.cdn-ncaq-net-sync or null;
  origin = config.services.cloudflared.tunnels.seminar.ingress."cdn.ncaq.net";
  curl = lib.getExe pkgs.curl;
in
if cdnSync == null || !cdnSync.enable then
  null
else
  {
    staging_user = cdnSync.stagingUser;
    deploy_public = cdnSync.deployPublic;
    deploy_stamp = cdnSync.deployStamp;
    inherit curl origin;
  }
