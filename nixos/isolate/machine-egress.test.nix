# `machine-egress.nix`が、`local.machineEgress`の宣言の通りの許可リストを組み立てることを確かめる。
#
# 許し過ぎるルールになっても、評価とブートは通り、マシンの中のサービスも動き続けるので気付けない。
# 書いたルールの構文は、ルールセットをビルドする時に`nft --check`が見ている。
# 実機で読み込まれていることは、ブートテストの`nftables`が見る。
{ lib, localLib }:
let
  inherit (localLib.nftablesRules) parse matches;

  stub = {
    options = {
      assertions = lib.mkOption {
        type = lib.types.listOf lib.types.unspecified;
        default = [ ];
      };
      networking = {
        nat.internalInterfaces = lib.mkOption { type = lib.types.listOf lib.types.str; };
        nftables.tables = lib.mkOption {
          type = lib.types.attrsOf (lib.types.attrsOf lib.types.str);
          default = { };
        };
      };
      local.tailscale = {
        ipv4Range = lib.mkOption { type = lib.types.str; };
        ipv6Range = lib.mkOption { type = lib.types.str; };
      };
    };
  };

  lan = "192.168.10.0/24";
  destination = "fd00::61";

  evaluated =
    (lib.evalModules {
      specialArgs = { inherit localLib; };
      modules = [
        ./machine-egress.nix
        ./machines.nix
        stub
        {
          networking.nat.internalInterfaces = [ "ve-*" ];
          local = {
            tailscale = {
              ipv4Range = "100.64.0.0/10";
              ipv6Range = "fd7a:115c:a1e0::/48";
            };
            machines =
              lib.genAttrs
                [
                  "closed"
                  "internet"
                  "lan"
                  "destination"
                ]
                (name: {
                  networked = true;
                  interface = "ve-${name}";
                  logSocket = "/run/${name}";
                });
            machineEgress = {
              closed = { };
              internet.internet = true;
              lan = {
                internet = true;
                inherit lan;
              };
              destination.destinations = [
                {
                  address = destination;
                  tcpPorts = [
                    443
                    3900
                  ];
                }
              ];
            };
          };
        }
      ];
    }).config;

  failedAssertions = lib.filter (a: !a.assertion) evaluated.assertions;

  rules = lib.filter (rule: rule != [ ]) (
    parse evaluated.networking.nftables.tables.machine-egress.content
  );

  # コメントは人が読むためのものなので比べない。
  withoutComment =
    rule:
    lib.concatStringsSep " " (
      lib.take (lib.lists.findFirstIndex (word: word == "comment") (lib.length rule) rule) rule
    );
  rulesOf = name: map withoutComment (lib.filter (matches [ "ve-${name}" ]) rules);

  # 期待値は、実装の式を書き写さずに、宣言ごとに手で決める。
  expected = {
    closed = [ "iifname ve-closed counter drop" ];
    internet = [
      "iifname ve-internet ip daddr != @private-networks accept"
      # nexthopの条件が外れると、自宅LANの機器のグローバルなアドレスへ黙って届くようになる。
      "iifname ve-internet ip6 daddr != @private-networks6 rt ip6 nexthop fe80::/10 accept"
      "iifname ve-internet counter drop"
    ];
    lan = [
      "iifname ve-lan ip daddr != @private-networks accept"
      "iifname ve-lan ip daddr ${lan} accept"
      "iifname ve-lan ip6 daddr != @private-networks6 accept"
      "iifname ve-lan counter drop"
    ];
    # マシン同士はIPv6で繋ぐので、`ip daddr`になると宛先へ届かなくなる。
    destination = [
      "iifname ve-destination ip6 daddr ${destination} tcp dport 443 3900 accept"
      "iifname ve-destination counter drop"
    ];
  };
  mismatches = lib.filterAttrs (name: wanted: rulesOf name != wanted) expected;

  hasRule = words: lib.any (matches words) rules;
  # `fe80::/10`は許可のルールにもあるので、
  # 範囲だけが書かれた、集合の要素の行を探す。
  missingRanges = lib.filter (range: !lib.elem [ range ] rules) [
    # 自宅LANと他のコンテナ。
    "192.168.0.0/16"
    # tailnet。
    "100.64.0.0/10"
    # tailnetと他のコンテナを含むULAの全体。
    "fc00::/7"
    "fe80::/10"
  ];
in
assert lib.assertMsg (failedAssertions == [ ])
  "正しい宣言で検査が落ちました: ${lib.concatMapStringsSep "; " (a: a.message) failedAssertions}";
assert lib.assertMsg (mismatches == { })
  "許可リストのルールが宣言と違います: ${
    lib.concatMapAttrsStringSep "; " (name: _: "${name}: ${builtins.toJSON (rulesOf name)}") mismatches
  }";
assert lib.assertMsg (hasRule [
  "iifname"
  "ve-*"
  "jump"
  "egress"
]) "マシンからの転送が許可リストへ回されません";
assert lib.assertMsg (
  missingRanges == [ ]
) "インターネットではない宛先の範囲に含まれないものがあります: ${lib.concatStringsSep ", " missingRanges}";
# どのマシンのルールにも一致しなかったものを落とす。
assert lib.assertMsg (
  withoutComment (lib.last (lib.filter (matches [ "drop" ]) rules)) == "counter drop"
) "宣言の無いマシンからの転送を最後に落としていません";
true
