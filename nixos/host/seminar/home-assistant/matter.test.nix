# Home Assistantのコンテナの中で、Matterのコントローラと自宅LANのインタフェースが意図した形で動いて、
# 自宅LANから届くものと経路が絞られていることを確認します(`matter.nix`)。
#
# テストにはMatterの機器が無いので、
# コントローラが動いて、機器を見付けるmDNSがfirewallを通ることまでを見ます。
{
  lib,
  localLib,
  testers,
  seminar,
}:
let
  inherit (seminar) pkgs;
  container = import ./test/container.nix {
    inherit
      lib
      localLib
      testers
      seminar
      ;
  };
  inherit (container)
    address
    guestLanInterface
    peerInterface
    hass
    ;
  inherit (seminar.config.local.homeAssistant) port;
  inherit (seminar.config.serviceUser.hass) uid gid;
  # テストが送るUDPを、コンテナ自身が送るmDNSと見分けるための送信元のポートです。
  probeSourcePort = 40000;
  # 開けていないポートの代表です。
  closedUdpPort = 5354;
  acceptedTable = "home-assistant-matter-test";
  # Threadのボーダールータが配る経路の代わりです。
  threadPrefix = "fd12:3456:789a::/64";
  # 自宅LANの機器が乗っ取られて、偽の広告を流している状態です。
  # デフォルトルータとしては名乗らず、経路だけを配ります。
  rogueRouterConfig = pkgs.writeText "home-assistant-rogue-router.conf" ''
    interface ${peerInterface} {
      AdvSendAdvert on;
      MinRtrAdvInterval 3;
      MaxRtrAdvInterval 4;
      AdvDefaultLifetime 0;
      route ${address.host6}/128 { AdvRoutePreference high; };
      route 2000::/3 { AdvRoutePreference high; };
      route ${threadPrefix} { AdvRoutePreference high; };
    };
  '';
in
container.runTest {
  name = "matter";
  script = ./matter.test.py;

  # コンテナの中のfirewallが受け入れた、LANからの通信を数えます。
  # 同じフックでfirewallより後に動くので、落とされたものはここへ来ません。
  hassModule.networking.nftables.tables.${acceptedTable} = {
    family = "inet";
    content = ''
      counter mdns-unicast { }
      counter mdns-multicast { }
      counter closed-udp { }
      counter spoofed-http-arrived { }
      counter spoofed-http { }

      # firewallより前に動くので、落とされるものも数えます。
      chain prerouting {
        type filter hook prerouting priority raw; policy accept;
        iifname "${guestLanInterface}" ip6 saddr ${address.host6} tcp dport ${toString port} counter name spoofed-http-arrived
      }

      chain input {
        type filter hook input priority filter + 10; policy accept;
        iifname != "${guestLanInterface}" return
        ip6 saddr ${address.host6} tcp dport ${toString port} counter name spoofed-http
        udp sport ${toString probeSourcePort} jump probe
      }

      chain probe {
        ip6 daddr fe80::/10 udp dport 5353 counter name mdns-unicast
        ip6 daddr ff02::fb udp dport 5353 counter name mdns-multicast
        udp dport ${toString closedUdpPort} counter name closed-udp
      }
    '';
  };

  args = {
    # LANの機器と直に話すmatterjs-serverから、読めてはいけないものです。
    # Home Assistantの認証情報と、ホストのシステムバスを見せる場所があります。
    secret_dirs = [
      "${hass.services.home-assistant.configDir}/.storage"
      "/run/home-assistant-account"
      "/run/host-dbus"
    ];
    matter_state_dir = "/var/lib/${hass.systemd.services.matterjs-server.serviceConfig.StateDirectory}";
    matter_uid = uid;
    matter_gid = gid;
    host_address = address.host6;
    inherit port;
    matter_port = hass.services.matterjs-server.port;
    guest_lan_interface = guestLanInterface;
    peer_interface = peerInterface;
    radvd = lib.getExe' pkgs.radvd "radvd";
    rogue_router_config = "${rogueRouterConfig}";
    thread_prefix = threadPrefix;
    accepted_table = acceptedTable;
    probe_source_port = probeSourcePort;
    closed_udp_port = closedUdpPort;
  };
}
