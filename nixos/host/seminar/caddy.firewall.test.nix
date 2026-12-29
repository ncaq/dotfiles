# ホストのCaddyへ名前を向けたコンテナとmicroVMとexit node経由の端末が、
# 向けた先のアドレスの443へ届く許可と待ち受けが揃っていることを、実機の構成で確かめる。
#
# 名前を向ける対応は`local.caddyMachineHosts`と`local.caddyInternalHosts`にあり、
# firewallの許可とCaddyの待ち受けは`caddy.nix`がそこから組み立てる。
# どれかが食い違っても評価とブートは通り、名前は引けるのに何のエラーも出ずに繋がらなくなる。
# キャッシュを使うCIは時間切れを待ってから諦めて、全てをビルドし直すだけになる。
{
  lib,
  localLib,
  seminar,
}:
let
  inherit (seminar) config;
  inherit (config.local) caddyMachineHosts caddyInternalHosts;
  inherit (localLib.nftablesRules) parse matches;

  # 宛先のポートで許可しているルール。
  acceptRules = lib.filter (matches [
    "dport"
    "accept"
  ]) (parse config.networking.nftables.tables.nixos-fw.content);

  machineRules = lib.mapAttrs (
    machine: _: lib.filter (matches [ config.local.machineEgress.${machine}.interface ]) acceptRules
  ) caddyMachineHosts;

  # 名前を向けたのに、そのマシンから届く許可が無いアドレス。
  unreachable = lib.concatLists (
    lib.mapAttrsToList (
      machine: hosts:
      map (address: "${machine} -> ${address}") (
        lib.filter (
          address:
          !lib.any (matches [
            "daddr"
            address
            "443"
          ]) machineRules.${machine}
        ) (lib.attrNames hosts)
      )
    ) caddyMachineHosts
  );

  # 宛先を絞らずに許可しているマシン。
  # 向けた先へは届き続けるので、ホストの他のアドレスへも届くようになったことには気付けない。
  unrestricted = lib.attrNames (
    lib.filterAttrs (_: lib.any (rule: !matches [ "daddr" ] rule)) machineRules
  );

  # 広告したサブネットルートで端末が繋ぎに来るのに、Tailscaleのインタフェースからの許可が無いアドレス。
  # tailscaledの`ts-input`が受け入れても、nftablesでは同じフックの全てのベースチェインを通るので、
  # NixOSのfirewallにも許可が要る。
  unreachableFromTailnet = lib.filter (
    address:
    !lib.any (matches [
      config.services.tailscale.interfaceName
      "saddr"
      config.local.tailscale.ipv6Range
      "daddr"
      address
      "443"
    ]) acceptRules
  ) (lib.attrNames caddyInternalHosts);

  # 名前を向けたアドレスで、Caddyがその名前を受けていないもの。
  isBound =
    name: address:
    lib.any (matches [
      "bind"
      "[${address}]"
    ]) (parse config.services.caddy.virtualHosts.${name}.extraConfig);
  unbound = lib.concatLists (
    lib.concatMap (lib.mapAttrsToList (
      address: names: map (name: "${name} (${address})") (lib.filter (name: !isBound name address) names)
    )) ([ caddyInternalHosts ] ++ lib.attrValues caddyMachineHosts)
  );
in
assert lib.assertMsg (
  caddyMachineHosts != { } && caddyInternalHosts != { }
) "ホストのCaddyへ向けた名前がありません";
assert lib.assertMsg (
  unreachable == [ ]
) "マシンから、名前を向けたアドレスの443へ届く許可がありません: ${lib.concatStringsSep ", " unreachable}";
assert lib.assertMsg (
  unrestricted == [ ]
) "宛先のアドレスを絞らずにホストへの接続を許可しているマシンがあります: ${lib.concatStringsSep ", " unrestricted}";
assert lib.assertMsg (
  unreachableFromTailnet == [ ]
) "tailnetから、広告しているアドレスの443へ届く許可がありません: ${lib.concatStringsSep ", " unreachableFromTailnet}";
assert lib.assertMsg (
  unbound == [ ]
) "名前を向けたアドレスで、Caddyが待ち受けていません: ${lib.concatStringsSep ", " unbound}";
true
