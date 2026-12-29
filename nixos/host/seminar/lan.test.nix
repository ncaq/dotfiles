# 自宅LANのインタフェースへ開けている許可が、
# 全て送信元アドレスでも絞られていることを、実機の構成で確かめる。
# LANのインタフェースにはグローバルIPv6アドレスも付いているので、
# インタフェース単位の許可はインターネットからも届く経路を塞げない。
# `nixos/server/ssh.nix`は送信元で絞っているが、
# `networking.firewall.interfaces.<lan>`への代入に書き換えられても、
# `ip6 saddr fe80::/10`が外れても、評価とブートは通ったまま退行する。
#
# 組み立て終わったルールセットを見るので、
# どのモジュールがどの形で書いたかに依存せず、
# LANのインタフェースへ開けた全てのルールをまとめて守れる。
{
  lib,
  localLib,
  seminar,
}:
let
  inherit (seminar) config;
  inherit (config.local) lan;
  inherit (localLib.nftablesRules) parse matches;

  lanRules = lib.filter (matches [
    "iifname"
    lan.interface
    "dport"
  ]) (parse config.networking.nftables.tables.nixos-fw.content);

  unrestricted = lib.filter (rule: !matches [ "saddr" ] rule) lanRules;

  # sshとmoshの許可はtailnet側と同じポートの組から来るので、
  # IPv4のLANのサブネットとIPv6のリンクローカルの両方の形で存在することも見る。
  wantedSsh =
    lib.mapCartesianProduct
      ({ source, port }: [
        "saddr"
        source
        "tcp"
        (toString port)
        "accept"
      ])
      {
        source = [
          lan.ipv4Subnet
          "fe80::/10"
        ];
        port = config.local.ssh.firewallRule.allowedTCPPorts;
      };
  missingSsh = lib.filter (wanted: !lib.any (matches wanted) lanRules) wantedSsh;

  show = lib.concatMapStringsSep "; " (lib.concatStringsSep " ");
in
assert lib.assertMsg (lanRules != [ ]) "自宅LANのインタフェースへの許可が1つも見付かりません";
assert lib.assertMsg (unrestricted == [ ]) "自宅LANのインタフェースに、送信元で絞っていない許可があります: ${show unrestricted}";
assert lib.assertMsg (
  wantedSsh != [ ] && missingSsh == [ ]
) "自宅LANからのsshの許可がありません: ${show missingSsh}";
true
