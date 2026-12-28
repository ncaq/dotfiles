# テストVMには自宅LANの物理NICが無いので、
# Home Assistantのコンテナへ渡すmacvlanの元を、vethの片方に差し替えます。
# もう片方を自宅LANの機器の側として、`../script/home-assistant.py`がコンテナへ繋ぎます。
#
# 物理NICと同じ名前にしないのは、
# `../script/tailnet-only-proxy.py`がその名前のインタフェースを自分で作るためです。
{ lib, options, ... }:
let
  interface = "testlan";
  peer = "testlanpeer";
in
{
  # モジュールの最上位の形を`options`に依存させると評価が循環するので、`config`の中で分岐します。
  config = lib.optionalAttrs (options ? local.homeAssistant) {
    local.homeAssistant.lanInterface = interface;
    systemd.network = {
      netdevs."10-${interface}" = {
        netdevConfig = {
          Name = interface;
          Kind = "veth";
        };
        peerConfig.Name = peer;
      };
      networks."10-${interface}" = {
        matchConfig.Name = "${interface} ${peer}";
        networkConfig = {
          LinkLocalAddressing = "ipv6";
          # テストが流す偽のルータの広告を、コンテナだけに受け取らせます。
          IPv6AcceptRA = false;
        };
        linkConfig.RequiredForOnline = "no";
      };
    };
    # `../script/home-assistant-dhcp.py`が、ルータの代わりのDNSサーバを機器の側で動かします。
    networking.firewall.interfaces.${peer}.allowedUDPPorts = [ 53 ];
    # `../script/home-assistant-dhcp.py`が、見付けた機器をログから読みます。
    containers.hass.config.services.home-assistant.config.logger.logs."homeassistant.components.dhcp" =
      "debug";
  };
}
