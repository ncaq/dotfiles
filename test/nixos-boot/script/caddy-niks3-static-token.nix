# ホストのCaddyのniks3の入口が、静的なAPIトークンを拒否することを確認します。
#
# この入口はCloudflare Tunnelを通らないので、CloudflareのWAFが掛かりません。
# ランナのジョブは持ち込まれたコードが動くので、
# Caddyが同じ条件で拒否しないと、漏れた静的なAPIトークンで任意のNARを署名付きで置けてしまいます。
# 条件が崩れて素通りになっても、評価とブートは通ったままになります。
#
# 拒否はCaddyの`respond`で`reverse_proxy`より前に行うので、
# テストVMでniks3のコンテナが起動しなくても確かめられます。
# 通すべき要求は、Caddyを通ってniks3へ繋ぎに行き、403以外になります。
#
# テストVMではランナのコンテナも起動しないので、
# Caddyが待ち受けるvethのホスト側アドレスはインタフェースごと存在しません。
# テストの中でそのアドレスをloopbackに付けて、ホスト自身から繋ぎます。
# 発火条件は守りたいもの(Caddyがniks3の名前を受けているホスト)基準にします。
{
  lib,
  pkgs,
  config,
  ...
}:
let
  # niks3の名前から、Caddyがその名前を受けているアドレスの1つへの対応。
  # 名前を向けたマシンが無いとCaddyはその名前を受けないので、対象から外す。
  endpoints = lib.filterAttrs (_: address: address != null) (
    lib.mapAttrs' (
      name: _:
      let
        host = "${name}.ncaq.net";
      in
      lib.nameValuePair host (
        lib.findFirst (address: address != null) null (
          lib.concatMap (hosts: lib.attrNames (lib.filterAttrs (_: names: lib.elem host names) hosts)) (
            lib.attrValues (config.local.caddyMachineHosts or { })
          )
        )
      )
    ) (config.local.niks3.instances or { })
  );
in
if endpoints == { } then
  null
else
  {
    curl = lib.getExe pkgs.curl;
    ip = lib.getExe' pkgs.iproute2 "ip";
    inherit endpoints;
  }
