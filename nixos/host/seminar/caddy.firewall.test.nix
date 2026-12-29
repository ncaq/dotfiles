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

  interfaceOf = machine: config.local.machineEgress.${machine}.interface;
  toCaddy = address: [
    "daddr"
    address
    "443"
  ];
  # あるはずの許可を、ルールに含まれる単語で表したもの。
  wantedRules =
    lib.concatLists (
      lib.mapAttrsToList (
        machine: hosts: map (address: [ (interfaceOf machine) ] ++ toCaddy address) (lib.attrNames hosts)
      ) caddyMachineHosts
    )
    # 広告したサブネットルートで繋ぎに来る端末の分。
    # tailscaledの`ts-input`が受け入れても、nftablesでは同じフックの全てのベースチェインを通るので、
    # NixOSのfirewallにも許可が要る。
    ++ map (
      address:
      [
        config.services.tailscale.interfaceName
        "saddr"
        config.local.tailscale.ipv6Range
      ]
      ++ toCaddy address
    ) (lib.attrNames caddyInternalHosts);
  missingRules = lib.filter (words: !lib.any (matches words) acceptRules) wantedRules;

  # 宛先を絞らずに許可しているマシン。
  # 向けた先へは届き続けるので、ホストの他のアドレスへも届くようになったことには気付けない。
  unrestricted = lib.filter (
    machine:
    lib.any (rule: matches [ (interfaceOf machine) ] rule && !matches [ "daddr" ] rule) acceptRules
  ) (lib.attrNames caddyMachineHosts);

  # 名前を向けたアドレスで、Caddyがその名前を受けていないもの。
  unbound = lib.concatLists (
    lib.concatMap (lib.mapAttrsToList (
      address: names:
      map (name: "${name} (${address})") (
        lib.filter (
          name: !lib.elem "[${address}]" config.services.caddy.virtualHosts.${name}.listenAddresses
        ) names
      )
    )) ([ caddyInternalHosts ] ++ lib.attrValues caddyMachineHosts)
  );
in
assert lib.assertMsg (
  caddyMachineHosts != { } && caddyInternalHosts != { }
) "ホストのCaddyへ向けた名前がありません";
assert lib.assertMsg (missingRules == [ ])
  "名前を向けたアドレスの443へ届く許可がありません: ${
    lib.concatMapStringsSep "; " (lib.concatStringsSep " ") missingRules
  }";
assert lib.assertMsg (
  unrestricted == [ ]
) "宛先のアドレスを絞らずにホストへの接続を許可しているマシンがあります: ${lib.concatStringsSep ", " unrestricted}";
assert lib.assertMsg (
  unbound == [ ]
) "名前を向けたアドレスで、Caddyが待ち受けていません: ${lib.concatStringsSep ", " unbound}";
true
