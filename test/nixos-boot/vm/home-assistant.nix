# テストVMには自宅LANの物理NICが無いので、
# Home Assistantのコンテナへ渡すmacvlanの元を、vethの片方に差し替えます。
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
      # もう片方が起動していないと、リンクが繋がりません。
      networks."10-${interface}" = {
        matchConfig.Name = "${interface} ${peer}";
        networkConfig.LinkLocalAddressing = "ipv6";
        linkConfig.RequiredForOnline = "no";
      };
    };
  };
}
