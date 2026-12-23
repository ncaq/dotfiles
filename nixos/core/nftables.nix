{ lib, config, ... }:
let
  # インタフェース名のワイルドカードは、nftablesでは`ve-*`のように`*`で書く。
  # iptables向けの資料から`ve-+`のように写すと、
  # nftablesではその名前そのものへの一致になって、評価もビルドも通ったまま何にも合わない。
  # その退行を評価時に止める。
  endsWithPlus = lib.hasSuffix "+";
  plusInternalInterfaces = lib.filter endsWithPlus config.networking.nat.internalInterfaces;
  plusFirewallInterfaces = lib.filter endsWithPlus (
    lib.attrNames config.networking.firewall.interfaces
  );
in
{
  # firewallとNATのバックエンドをnftablesにする。
  #
  # `iptables`コマンド自体がiptables-nftなので、
  # iptablesのバックエンドでもカーネルの側はnf_tablesで動く。
  # 変わるのはNixOSのモジュールがルールを組み立てる言語で、
  # `extraInputRules`や`extraForwardRules`や`filterForward`のような、
  # 新しい設定項目はnftablesバックエンドにしか無い。
  # 他のモジュールはnftablesを前提にして書く。
  #
  # WSLだけは`nixos/wsl/core.nix`がfirewall自体を無効にしていて、そこでこの設定も切っている。
  # 層の側で切れるように`mkDefault`にする。
  #
  # firewallの外で自分のルールを入れるtailscaledとrootless Dockerも、
  # それぞれ`nixos/core/tailscale.nix`と`nixos/client/docker.nix`でnftablesのバックエンドにしている。
  networking.nftables.enable = lib.mkDefault true;

  assertions = [
    {
      assertion = plusInternalInterfaces == [ ];
      message = "networking.nat.internalInterfaces contains iptables-style wildcards ${toString plusInternalInterfaces}; nftables wildcards end with `*`, not `+`";
    }
    {
      assertion = plusFirewallInterfaces == [ ];
      message = "networking.firewall.interfaces contains iptables-style wildcards ${toString plusFirewallInterfaces}; nftables wildcards end with `*`, not `+`";
    }
  ];
}
