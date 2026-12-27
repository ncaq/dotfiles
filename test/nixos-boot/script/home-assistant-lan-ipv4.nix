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
  # SSDPの探索を送る時の送信元のポートです。
  searchPort = 40001;
  acceptedTable = "home-assistant-lan-ipv4-test";
  # コンテナの中のfirewallより後に動いて、受け入れられた返事だけを数えます。
  acceptedRuleset = pkgs.writeText "home-assistant-lan-ipv4-accepted.nft" ''
    table inet ${acceptedTable} {
      counter ssdp-response { }

      chain input {
        type filter hook input priority filter + 10; policy accept;
        iifname "${guestLanInterface}" udp dport ${toString searchPort} counter name ssdp-response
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
    lan_address = config.local.homeAssistant.lanAddress4;
    peer_address = "${lanPrefix}2/24";
    lan_broadcast = "${lanPrefix}255";
    closed_ports = [
      config.local.homeAssistant.port
      hass.services.matterjs-server.port
    ];
    search_port = searchPort;
    accepted_table = acceptedTable;
    accepted_ruleset = "${acceptedRuleset}";
  }
