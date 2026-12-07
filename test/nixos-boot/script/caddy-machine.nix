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
  # 名前の長いコンテナはvethの名前が縮められて、複数のマシンが同じパターンになることがあります。
  # GitHub Actionsのランナのコンテナがそうなので、同じパターンのマシンのアドレスはまとめます。
  destinations = lib.zipAttrsWith (_: lib.concatLists) (
    lib.mapAttrsToList (machine: hosts: {
      ${config.local.machineEgress.${machine}.interface} = lib.attrNames hosts;
    }) machineHosts
  );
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
    for interface, addresses in ${builtins.toJSON destinations}.items():
        interface_rules = [r for r in https_rules if f'iifname "{interface}"' in r]
        assert interface_rules, (interface, input_allow)
        # 宛先が複数あると`ip6 daddr { a, b }`の形で並ぶので、区切りのカンマを外して比べる。
        for address in addresses:
            assert any(address in r.replace(",", " ").split() for r in interface_rules), (
                address,
                interface_rules,
            )
        unrestricted = [r for r in interface_rules if "daddr" not in r.split()]
        assert not unrestricted, unrestricted

    machine.wait_for_unit("caddy.service")
    for address in ${builtins.toJSON (lib.concatLists (lib.attrValues destinations))}:
        machine.wait_until_succeeds(
            f"${ss} --no-header --listening --tcp --numeric 'src [{address}]:443' | grep --quiet ."
        )
  ''
