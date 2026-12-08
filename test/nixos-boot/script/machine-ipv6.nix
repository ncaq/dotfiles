# コンテナとmicroVMがIPv6で外へ出るための土台が、
# `machine-egress`の許可リストとは別に揃っていることを確認します。
# 許可リストはfilterテーブルのルールの形しか見ないので、
# NATモジュールの`enableIPv6`が外れてIPv6のmasqueradeが消えても、
# vethやTAPへのULAの付与が設定から抜けても通ってしまいます。
#
# 以下を見ます。
#
# - IPv6のNATテーブルにmasqueradeがあること
# - IPv6アドレスを持つコンテナの設定ファイルに、ホスト側とコンテナ側のIPv6アドレスが書かれていること。
#   コンテナのinitはこのファイルを読んでコンテナ側のアドレスと経路を付けます
# - ホスト側のsystemd-networkdの設定ファイルに、宣言したIPv6アドレスが書かれていること。
#   コンテナのvethのホスト側とmicroVMのTAPはこちらで付けます
# - microVMのTAPに実際にIPv6アドレスが付くこと
#
# 2つの設定ファイルの中身は実機の構成を評価した結果で決まるので、
# テストVMの中で読まずに`assert`で確かめます。
#
# コンテナのvethは実際のインタフェースを見ません。
# テストVMでは秘密情報が無いので大半のコンテナが起動に失敗して、
# vethが作られないからです。
#
# microVMは、テストVMでも起動するものだけ実際のインタフェースを見ます。
# 起動しないmicroVMも、networkdの設定ファイルの検査の対象には入っています。
#
# TAPの名前はVMの名前から導かず、VMの`microvm.interfaces`から引きます。
# インタフェース名は15文字までなので、VMの名前より短い名前を付けることがあります。
{
  lib,
  pkgs,
  config,
  startsInTestVm,
  ...
}:
let
  nft = lib.getExe' pkgs.nftables "nft";
  inherit (config.networking) nat;
  ipv6Containers = lib.filterAttrs (_: c: c.hostAddress6 != null) config.containers;
  isIpv6 = address: lib.hasInfix ":" address;
  ipv6Networks = lib.filterAttrs (
    _: n: lib.any (a: isIpv6 a.Address) n.addresses
  ) config.systemd.network.networks;

  # 設定ファイルの行。前後の空白を除いて、行ごとに比べられるようにします。
  linesOf = text: map lib.trim (lib.splitString "\n" text);
  # 期待する行のうち、設定ファイルに無いものを`<ファイルの名前>: <行>`の形で返します。
  missingLines =
    file: lines: expected:
    map (line: "${file}: ${line}") (lib.subtractLists lines expected);
  missingContainerLines = lib.concatLists (
    lib.mapAttrsToList (
      name: c:
      missingLines "${name}.conf" (linesOf config.environment.etc."nixos-containers/${name}.conf".text) [
        "HOST_ADDRESS6=${c.hostAddress6}"
        "LOCAL_ADDRESS6=${c.localAddress6}"
      ]
    ) ipv6Containers
  );
  missingNetworkLines = lib.concatLists (
    lib.mapAttrsToList (
      name: n:
      let
        # systemd-networkdを無効にしたホストや、無効にした設定ファイルは、書かれないものとして扱います。
        unit = config.systemd.network.units."${name}.network" or null;
      in
      missingLines "${name}.network" (lib.optionals (unit != null && unit.enable) (linesOf unit.text)) (
        map (a: "Address=${a.Address}") (lib.filter (a: isIpv6 a.Address) n.addresses)
      )
    ) ipv6Networks
  );

  ipv6VmTaps = lib.filter (t: ipv6Networks ? "20-${t.tap}") (
    lib.concatLists (
      lib.mapAttrsToList (
        name: vm:
        map (interface: {
          inherit name;
          tap = interface.id;
        }) (lib.filter (interface: interface.type == "tap") vm.config.config.microvm.interfaces)
      ) (lib.filterAttrs (name: _: startsInTestVm name) (config.microvm.vms or { }))
    )
  );
in
assert lib.assertMsg (
  missingContainerLines == [ ]
) "コンテナの設定ファイルにIPv6アドレスが書かれていません: ${lib.concatStringsSep ", " missingContainerLines}";
assert lib.assertMsg (
  missingNetworkLines == [ ]
) "systemd-networkdの設定ファイルにIPv6アドレスが書かれていません: ${lib.concatStringsSep ", " missingNetworkLines}";
lib.optionalString (nat.enable && nat.enableIPv6) # python
  ''
    machine.wait_for_unit("nftables.service")
    nat6 = machine.succeed("${nft} list table ip6 nixos-nat")
    assert "masquerade" in nat6, nat6
  ''
+ lib.concatMapStrings (
  t:
  lib.concatMapStrings (
    a: # python
    ''
      machine.wait_for_unit("microvm@${t.name}.service")
      machine.wait_until_succeeds("ip -6 addr show dev ${t.tap} | grep -qF '${a.Address}'")
    '') (lib.filter (a: isIpv6 a.Address) ipv6Networks."20-${t.tap}".addresses)
) ipv6VmTaps
