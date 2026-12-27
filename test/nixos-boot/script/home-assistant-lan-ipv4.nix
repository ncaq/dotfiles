# Home Assistantのコンテナが自宅LANのIPv4の機器と直に話せて、
# LANから開いているのが機器を探した時の返事だけであることを確認します
# (`nixos/host/seminar/home-assistant/lan-ipv4.nix`)。
{
  lib,
  pkgs,
  config,
  ...
}:
let
  hass = config.containers.hass.config;
  # 差し替えた名前は`../vm/home-assistant.nix`にあります。
  guestLanInterface = "mv-testlan";
  # 自宅LANのIPv4アドレスの、最後の番号を除いた部分です。
  lanPrefix = lib.removeSuffix "0/24" config.local.lan.ipv4Subnet;
  lanAddress = config.local.homeAssistant.lanAddress4;
  ssdpAddress = "239.255.255.250";
  # SSDPの探索を送る時の送信元のポートです。
  searchPort = 40001;
  acceptedTable = "home-assistant-lan-ipv4-test";
  closedPorts = [
    config.local.homeAssistant.port
    hass.services.matterjs-server.port
  ];
  forClosedPorts = f: lib.concatMapStringsSep "\n" (port: f (toString port)) closedPorts;
  # LANからの通信を、コンテナの中のfirewallの前と後で数えます。
  # `input`は同じフックでfirewallより後に動くので、落とされたものはここへ来ません。
  acceptedRuleset = pkgs.writeText "home-assistant-lan-ipv4-accepted.nft" ''
    table inet ${acceptedTable} {
      counter mdns { }
      counter ssdp-advertisement { }
      counter ssdp-response { }
      ${forClosedPorts (port: ''
        counter arrived-${port} { }
        counter accepted-${port} { }
      '')}

      chain prerouting {
        type filter hook prerouting priority raw; policy accept;
        iifname != "${guestLanInterface}" return
        ${forClosedPorts (port: "tcp dport ${port} counter name arrived-${port}")}
      }

      chain input {
        type filter hook input priority filter + 10; policy accept;
        iifname != "${guestLanInterface}" return
        ip daddr ${lanAddress} udp dport 5353 counter name mdns
        ip daddr ${ssdpAddress} udp dport 1900 counter name ssdp-advertisement
        udp dport ${toString searchPort} counter name ssdp-response
        ${forClosedPorts (port: "tcp dport ${port} counter name accepted-${port}")}
      }
    }
  '';
in
if !(config.containers ? hass) then
  null
else
  {
    ip = lib.getExe' pkgs.iproute2 "ip";
    nc = lib.getExe pkgs.netcat-openbsd;
    nft = lib.getExe' pkgs.nftables "nft";
    ping = lib.getExe' pkgs.iputils "ping";
    socat = lib.getExe pkgs.socat;
    guest_lan_interface = guestLanInterface;
    lan_peer = "testlanpeer";
    lan_address = lanAddress;
    peer_address = "${lanPrefix}2";
    ssdp_address = ssdpAddress;
    lan_broadcast = "${lanPrefix}255";
    closed_ports = closedPorts;
    search_port = searchPort;
    accepted_table = acceptedTable;
    accepted_ruleset = "${acceptedRuleset}";
  }
