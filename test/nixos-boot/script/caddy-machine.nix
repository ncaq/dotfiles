# コンテナとmicroVMが、
# `local.caddyMachineHosts`の名前でホストのCaddyへ届くことを確認します。
# マシンの中ではその名前がvethやTAPのホスト側アドレスへ向いているので、
# Caddyがそのアドレスで待ち受けていて、
# NixOSのfirewallがそのマシンのインタフェースからそのアドレスの443を許可している必要があります。
#
# どちらかが欠けても評価とブートは通ります。
# 名前は引けるのに繋がらなくなり、
# キャッシュを使うCIは時間切れを待ってから諦めて、全てをビルドし直すだけになります。
{
  lib,
  pkgs,
  config,
  ...
}:
let
  nft = lib.getExe' pkgs.nftables "nft";
  ss = lib.getExe' pkgs.iproute2 "ss";
  machineHosts = config.local.caddyMachineHosts or { };
  destinations = lib.mapAttrs' (
    machine: hosts:
    lib.nameValuePair config.local.machineEgress.${machine}.interface (lib.attrNames hosts)
  ) machineHosts;
in
if machineHosts == { } then null else { inherit nft ss destinations; }
