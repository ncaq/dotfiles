# exit node経由の端末が、
# `local.caddyInternalHosts`の名前でホストのCaddyへ届く許可があることを確認します。
# 端末は広告されたサブネットルートでvethのホスト側アドレスへ繋ぎに来るので、
# NixOSのfirewallでTailscaleのインタフェースからの443を許可している必要があります。
#
# iptablesの頃はtailscaledの`ts-input`のACCEPTでNixOSのfirewallの評価が終わっていたので、
# この許可が無くても届いていました。
# nftablesでは同じフックの全てのベースチェインを通るので、
# 許可が消えたり、インタフェースやアドレスが`local.caddyInternalHosts`と食い違ったりすると、
# 評価とブートは通ったまま、端末からは何のエラーも出ずに繋がらなくなります。
#
# テストVMではtailscaledを止めていますが、
# 許可は`nixos/host/seminar/caddy.nix`がtailscaledの有無に関わらず入れるので検査できます。
# 発火条件は守りたいもの(`local.caddyInternalHosts`を宣言しているホスト)基準にします。
{
  lib,
  pkgs,
  config,
  ...
}:
let
  nft = lib.getExe' pkgs.nftables "nft";
  internalHosts = config.local.caddyInternalHosts or { };
in
if internalHosts == { } then
  null
else
  {
    inherit nft;
    tailscale_interface = config.services.tailscale.interfaceName;
    tailscale_ipv6_range = config.local.tailscale.ipv6Range;
    internal_hosts = lib.attrNames internalHosts;
  }
