{ publicDns, ... }:
let
  # IPv6のサーバを先に並べ、IPv4のサーバを後ろに足す。
  encryptedDns = publicDns.toResolved (publicDns.ipv6 ++ publicDns.ipv4);
in
{
  config = {
    networking = {
      networkmanager = {
        enable = true;
        # NMが「Wired connection 1」のような一時プロファイル(nm-generated=true)を、
        # 明示プロファイルのない管理対象NICに自動生成するのを抑止する。
        # 宣言的に書いたプロファイル以外がランタイムに出現するのを防ぐ。
        settings.main.no-auto-default = "*";
      };
      # NetworkManagerが既定で有効にするが、
      # モデムを持つホストは無いので動かさない。
      modemmanager.enable = false;
      nameservers = encryptedDns;
    };

    # ホストがオンラインかどうかは`NetworkManager-wait-online.service`だけで決める。
    #
    # 外向きのリンクは全てNetworkManagerの管理で、
    # systemd-networkdを有効にするホストでも、
    # 任せているのはmicroVMのTAPやコンテナのvethのような内向きのリンクだけ。
    # `systemd-networkd-wait-online.service`は管理する全てのリンクの設定が終わるのを待つが、
    # 内向きのリンクは相手のVMやコンテナが起動するまで設定が終わらない。
    # `network-online.target`を待つサービスの後に起動する相手が1つでもあると、
    # 互いを待ち合ってタイムアウトまで進まなくなる。
    #
    # テストVMには実機のNICが無くsystemd-networkdが待つリンクが揃わないので、
    # ブートのテストでも待たないことが要る。
    systemd.network.wait-online.enable = false;

    programs = {
      nm-applet = {
        enable = true;
      };
    };

    # 暗号化や検証の方針は`nixos/core/resolved.nix`にある。
    services.resolved = {
      enable = true;
      settings.Resolve.FallbackDNS = encryptedDns;
    };
  };
}
