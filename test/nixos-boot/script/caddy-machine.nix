# コンテナとmicroVMが、
# `local.caddyMachineHosts`の名前でホストのCaddyへ届くことを確認します。
# マシンの中ではその名前がvethやTAPのホスト側アドレスへ向いているので、
# Caddyがそのアドレスで待ち受けていて、
# NixOSのfirewallがそのマシンのインタフェースからそのアドレスの443を許可している必要があります。
#
# どちらかが欠けても評価とブートは通ります。
# 名前は引けるのに繋がらなくなり、
# キャッシュを使うCIは時間切れを待ってから諦めて、全てをビルドし直すだけになります。
#
# 許可が宛先アドレスで絞られていることも見ます。
# インタフェースだけの許可に戻っても名前の先へは届き続けるので、
# CIのジョブからホストの他のアドレスの443へ届くようになったことには気付けません。
#
# テストVMではランナのコンテナもniks3のコンテナも秘密情報が無くて起動しませんが、
# Caddyは未割当のアドレスにも待ち受けるので、インタフェースが無くても検査できます。
# 発火条件は守りたいもの(`local.caddyMachineHosts`を宣言しているホスト)基準にします。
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
  # マシンのインタフェースから、そのマシンが名前を向けているアドレスのリストへの対応。
  destinations = lib.mapAttrs' (
    machine: hosts:
    lib.nameValuePair config.local.machineEgress.${machine}.interface (lib.attrNames hosts)
  ) machineHosts;
in
if machineHosts == { } then null else { inherit nft ss destinations; }
