/**
  Home Assistantの基本の設定のうち、自宅の位置以外を宣言する。

  YAMLに書かずに`.storage`のファイルへ書き込む理由は、`container.nix`の`homeassistant.time_zone`に書いている。
  画面で変えても、次に起動した時にここの値へ戻る。
*/
{ config, ... }:
let
  inherit (config.local.homeAssistant) updateStorage;
in
{
  containers.hass.config =
    {
      lib,
      pkgs,
      config,
      ...
    }:
    let
      declared = {
        location_name = "自宅";
        language = "ja";
        country = "JP";
        currency = "JPY";
        unit_system_v2 = "metric";
        time_zone = config.time.timeZone;
        # 自宅に居ると見なす、自宅の位置からの半径。単位はメートル。
        radius = 100;
      };
      # 状態を作り直した時のファイルは最初の版の形で、
      # そのまま読ませると、今の版の形への変換が言語を英語で上書きする。
      # 変換で足される項目は全て上で宣言しているので、変換が済んだ形として書く。
      setCoreConfig = pkgs.writeText "home-assistant-set-core-config.jq" ''
        .minor_version = ([.minor_version, 4] | max)
        | .data += ${builtins.toJSON declared}
      '';
    in
    {
      systemd.services.home-assistant.preStart = ''
        ${lib.getExe updateStorage} core.config --from-file ${setCoreConfig}
      '';
    };
}
