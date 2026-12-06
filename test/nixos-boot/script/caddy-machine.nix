# コンテナとmicroVMが、
# `local.caddyMachineHosts`の名前でホストのCaddyへ届くことを確認します。
# マシンの中ではその名前がvethやTAPのホスト側アドレスへ向いているので、
# Caddyがそのアドレスで待ち受けていて、
# NixOSのfirewallがそのマシンのインタフェースからの443を許可している必要があります。
#
# どちらかが欠けても評価とブートは通ります。
# 名前は引けるのに繋がらなくなり、
# キャッシュを使うCIは時間切れを待ってから諦めて、全てをビルドし直すだけになります。
#
# テストVMではランナのVMもniks3のコンテナも秘密情報が無くて起動しませんが、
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
  interfaces = map (machine: config.local.machineEgress.${machine}.interface) (
    lib.attrNames machineHosts
  );
  addresses = lib.concatMap lib.attrNames (lib.attrValues machineHosts);
in
lib.optionalString (machineHosts != { }) # python
  ''
    machine.wait_for_unit("nftables.service")
    input_allow = machine.succeed("${nft} list chain inet nixos-fw input-allow")
    https_rules = [
        line.strip()
        for line in input_allow.splitlines()
        if "tcp dport 443" in line and "accept" in line.split()
    ]
    for interface in ${builtins.toJSON interfaces}:
        assert any(f'iifname "{interface}"' in r for r in https_rules), (interface, input_allow)

    machine.wait_for_unit("caddy.service")
    for address in ${builtins.toJSON addresses}:
        machine.wait_until_succeeds(
            f"${ss} --no-header --listening --tcp --numeric 'src [{address}]:443' | grep --quiet ."
        )
  ''
