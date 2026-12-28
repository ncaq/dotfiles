# Home Assistantのコンテナ(`nixos/host/seminar/home-assistant`)が、
# 実機と同じ`pick`のユーザ名前空間と専用のネットワークの中で、
# ホストのBlueZと自宅LANとCaddyへ繋がる形になっていることを確認します。
#
# テストVMにはBluetoothのアダプタもMatterの機器も無いので、
# ホストのシステムバスの認証を通ることと、LANのインタフェースが使えることまでを見ます。
{
  lib,
  pkgs,
  config,
  ...
}:
let
  hass = config.containers.hass.config;
  python = hass.services.home-assistant.finalPackage.python3Packages.python.withPackages (ps: [
    ps.bleak
    ps.bluetooth-adapters
  ]);
  dbusProbe = pkgs.writeText "home-assistant-dbus-probe.py" (
    builtins.readFile ./home-assistant.dbus-probe.py
  );
  inherit (hass.systemd.services.home-assistant) environment;
  inherit (config.local.homeAssistant) port;
  hostAddress = config.machineAddresses.hass.host6;
  # 差し替えた名前は`../vm/home-assistant.nix`にあります。
  guestLanInterface = "mv-testlan";
  # テストが送るUDPを、コンテナやホストのAvahiが送るmDNSと見分けるための送信元のポートです。
  probeSourcePort = 40000;
  # 開けていないポートの代表です。
  closedUdpPort = 5354;
  # コンテナの中のfirewallが受け入れた、LANからの通信を数えます。
  # 同じフックでfirewallより後に動くので、落とされたものはここへ来ません。
  acceptedTable = "home-assistant-test";
  acceptedRuleset = pkgs.writeText "home-assistant-accepted.nft" ''
    table inet ${acceptedTable} {
      counter mdns-unicast { }
      counter mdns-multicast { }
      counter closed-udp { }
      counter spoofed-http-arrived { }
      counter spoofed-http { }

      # firewallより前に動くので、落とされるものも数えます。
      chain prerouting {
        type filter hook prerouting priority raw; policy accept;
        iifname "${guestLanInterface}" ip6 saddr ${hostAddress} tcp dport ${toString port} counter name spoofed-http-arrived
      }

      chain input {
        type filter hook input priority filter + 10; policy accept;
        iifname != "${guestLanInterface}" return
        ip6 saddr ${hostAddress} tcp dport ${toString port} counter name spoofed-http
        udp sport ${toString probeSourcePort} jump probe
      }

      chain probe {
        ip6 daddr fe80::/10 udp dport 5353 counter name mdns-unicast
        ip6 daddr ff02::fb udp dport 5353 counter name mdns-multicast
        udp dport ${toString closedUdpPort} counter name closed-udp
      }
    }
  '';
  lanPeer = "testlanpeer";
  # Threadのボーダールータが配る経路の代わりです。
  threadPrefix = "fd12:3456:789a::/64";
  # 自宅LANの機器が乗っ取られて、偽の広告を流している状態です。
  # デフォルトルータとしては名乗らず、経路だけを配ります。
  rogueRouterConfig = pkgs.writeText "home-assistant-rogue-router.conf" ''
    interface ${lanPeer} {
      AdvSendAdvert on;
      MinRtrAdvInterval 3;
      MaxRtrAdvInterval 4;
      AdvDefaultLifetime 0;
      route ${hostAddress}/128 { AdvRoutePreference high; };
      route 2000::/3 { AdvRoutePreference high; };
      route ${threadPrefix} { AdvRoutePreference high; };
    };
  '';
in
if !(config.containers ? hass) then
  null
else
  {
    curl = lib.getExe pkgs.curl;
    ip = lib.getExe' pkgs.iproute2 "ip";
    nc = lib.getExe pkgs.netcat-openbsd;
    nft = lib.getExe' pkgs.nftables "nft";
    nsenter = lib.getExe' pkgs.util-linux "nsenter";
    config_dir = hass.services.home-assistant.configDir;
    account_dir = "/run/home-assistant-account";
    matter_state_dir = "/var/lib/${hass.systemd.services.matterjs-server.serviceConfig.StateDirectory}";
    matter_uid = config.serviceUser.hass.uid;
    matter_gid = config.serviceUser.hass.gid;
    ping = lib.getExe' pkgs.iputils "ping";
    container_address = config.machineAddresses.hass.guest6;
    host_address = hostAddress;
    ollama_url = config.local.ollamaFailover.url;
    inherit port;
    matter_port = hass.services.matterjs-server.port;
    guest_lan_interface = guestLanInterface;
    lan_peer = lanPeer;
    radvd = lib.getExe' pkgs.radvd "radvd";
    rogue_router_config = "${rogueRouterConfig}";
    thread_prefix = threadPrefix;
    accepted_table = acceptedTable;
    accepted_ruleset = "${acceptedRuleset}";
    probe_source_port = probeSourcePort;
    closed_udp_port = closedUdpPort;
    dbus_probe = "${lib.getExe' python "python3"} ${dbusProbe}";
    # 実際のユニットが使う値で確かめます。
    dbus_environment = {
      inherit (environment) DBUS_SYSTEM_BUS_ADDRESS BLEAK_DBUS_AUTH_UID;
    };
  }
