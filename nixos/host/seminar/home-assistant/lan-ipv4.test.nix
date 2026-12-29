# Home Assistantのコンテナが自宅LANのIPv4の機器と直に話せて、
# LANから開いているのが機器を探した時の返事だけであることを確認します(`lan-ipv4.nix`)。
{
  lib,
  localLib,
  testers,
  seminar,
}:
let
  container = import ./test/container.nix {
    inherit
      lib
      localLib
      testers
      seminar
      ;
  };
  inherit (container) guestLanInterface;
  lanAddress = seminar.config.local.homeAssistant.lanAddress4;
  peerAddress = container.lanAddress4 2;
  ssdpAddress = "239.255.255.250";
  acceptedTable = "home-assistant-lan-ipv4-test";
in
container.runTest {
  name = "lan-ipv4";
  script = ./lan-ipv4.test.py;

  # コンテナの中のfirewallが受け入れた、LANからの通信を数えます。
  # 同じフックでfirewallより後に動くので、落とされたものはここへ来ません。
  hassModule.networking.nftables.tables.${acceptedTable} = {
    family = "inet";
    content = ''
      counter mdns { }
      counter ssdp-advertisement { }

      chain input {
        type filter hook input priority filter + 10; policy accept;
        iifname != "${guestLanInterface}" return
        ip daddr ${lanAddress} udp dport 5353 counter name mdns
        ip daddr ${ssdpAddress} udp dport 1900 counter name ssdp-advertisement
      }
    '';
  };

  lanModule.systemd.network.networks."10-${container.peerInterface}".address = [
    "${peerAddress}/24"
  ];

  args = {
    guest_lan_interface = guestLanInterface;
    lan_address = lanAddress;
    peer_address = peerAddress;
    ssdp_address = ssdpAddress;
    lan_broadcast = container.lanAddress4 255;
    closed_ports = [
      seminar.config.local.homeAssistant.port
      container.hass.services.matterjs-server.port
    ];
    accepted_table = acceptedTable;
  };
}
