# Home Assistantが自宅LANの機器を、機器の流すDHCPの要求からも、
# ARPとPTRの問い合わせからも見付けられることを確認します
# (`nixos/host/seminar/home-assistant/dhcp.nix`と`lan-ipv4.nix`)。
#
# どちらも使えない時は、Home Assistantは動いたまま、何も見付からないだけになります。
# 見付けたことはデバッグのログにだけ出るので、`../vm/home-assistant.nix`で出させます。
{
  lib,
  pkgs,
  config,
  ...
}:
let
  inherit (config.local.lan) ipv4Subnet gateway4;
  # 自宅LANのIPv4アドレスの、最後の番号を除いた部分です。
  lanPrefix = lib.removeSuffix "0/24" ipv4Subnet;
  ptrAddress = "${lanPrefix}2";
  ptrHostname = "ptr-probe";
  # LANの機器の名前を答えるルータの代わりです。
  dnsmasq = lib.escapeShellArgs [
    (lib.getExe pkgs.dnsmasq)
    "--keep-in-foreground"
    "--conf-file=/dev/null"
    "--user=root"
    "--no-resolv"
    "--no-hosts"
    "--bind-interfaces"
    "--except-interface=lo"
    "--listen-address=${gateway4}"
    "--ptr-record=${lib.concatStringsSep "." (lib.reverseList (lib.splitString "." ptrAddress))}.in-addr.arpa,${ptrHostname}.example"
  ];
in
if !(config.containers ? hass) then
  null
else
  {
    ip = lib.getExe' pkgs.iproute2 "ip";
    # 差し替えた名前は`../vm/home-assistant.nix`にあります。
    lan_peer = "testlanpeer";
    gateway_address = gateway4;
    inherit dnsmasq;
    ptr_address = ptrAddress;
    ptr_hostname = ptrHostname;
    dhcp_request = "${pkgs.writers.writePython3 "home-assistant-dhcp-request" { } (
      builtins.readFile ./home-assistant-dhcp.request.py
    )}";
    dhcp_address = "${lanPrefix}50";
    dhcp_hostname = "dhcp-probe";
  }
