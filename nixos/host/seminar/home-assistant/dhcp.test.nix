# Home Assistantが自宅LANの機器を、機器の流すDHCPの要求からも、
# ARPとPTRの問い合わせからも見付けられることを確認します(`dhcp.nix`と`lan-ipv4.nix`)。
#
# どちらも使えない時は、Home Assistantは動いたまま、何も見付からないだけになります。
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
  inherit (seminar.config.local.lan) gateway4;
  ptrAddress = container.lanAddress4 2;
  ptrHostname = "ptr-probe";
in
container.runTest {
  name = "dhcp";
  script = ./dhcp.test.py;

  # 見付けたことはデバッグのログにだけ出ます。
  hassModule.services.home-assistant.config.logger.logs."homeassistant.components.dhcp" = "debug";

  # 自宅LANのルータと、機器の1つを兼ねます。
  lanModule = {
    systemd.network.networks."10-${container.peerInterface}".address = [
      "${gateway4}/24"
      "${ptrAddress}/24"
    ];
    # LANの機器の名前を答えるルータの代わりです。
    services.dnsmasq = {
      enable = true;
      resolveLocalQueries = false;
      settings = {
        no-resolv = true;
        no-hosts = true;
        bind-dynamic = true;
        except-interface = "lo";
        ptr-record = "${lib.concatStringsSep "." (lib.reverseList (lib.splitString "." ptrAddress))}.in-addr.arpa,${ptrHostname}.example";
      };
    };
  };

  args = {
    peer_interface = container.peerInterface;
    ptr_address = ptrAddress;
    ptr_hostname = ptrHostname;
    dhcp_address = container.lanAddress4 50;
    dhcp_hostname = "dhcp-probe";
  };
}
