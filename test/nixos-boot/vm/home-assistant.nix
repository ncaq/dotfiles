# テストVMには自宅LANの物理NICが無いので、
# Home Assistantのコンテナへ渡すmacvlanの元を、どこにも繋がらないインタフェースに差し替えます。
{ lib, options, ... }:
let
  interface = "testlan";
in
{
  # モジュールの最上位の形を`options`に依存させると評価が循環するので、`config`の中で分岐します。
  config = lib.optionalAttrs (options ? local.homeAssistant) {
    local.homeAssistant.lanInterface = interface;
    systemd.network = {
      netdevs."10-${interface}".netdevConfig = {
        Name = interface;
        Kind = "dummy";
      };
      # 起動していないと、コンテナの中のmacvlanのリンクも繋がりません。
      networks."10-${interface}" = {
        matchConfig.Name = interface;
        linkConfig.RequiredForOnline = "no";
      };
    };
  };
}
