# 自動化(`automation`)と、それが使う赤外線のリモコンのアクション(`switchbot-remote.nix`)が、
# 実機と同じ版のHome Assistantの中で、決めた値と順序の時にだけ操作を送ることを確認します。
{
  lib,
  runCommand,
  seminar,
}:
let
  probe = import ./test/probe.nix { inherit lib runCommand seminar; };
  inherit (probe) hass;
in
probe.check {
  name = "automation";
  component = "automation";
  extraPackages = ps: [ ps.switchbot-api ];
  arguments = {
    config = {
      inherit (hass.config)
        automation
        input_boolean
        input_number
        switchbot_remote
        ;
    };
    custom_components = map (
      component: "${component}/custom_components/${component.domain}"
    ) hass.customComponents;
    switchbot_sources = probe.switchbotSources;
  };
}
