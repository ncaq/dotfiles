# Home Assistantの自動化(`nixos/host/seminar/home-assistant/automation`)と、
# それが使う赤外線のリモコンのアクション(`switchbot-remote.nix`)が、
# 実機と同じ版のHome Assistantの中で、決めた値と順序の時にだけ操作を送ることを確認します。
{
  lib,
  pkgs,
  config,
  ...
}:
let
  hass = config.containers.hass.config.services.home-assistant;
  probe = import ../home-assistant-probe.nix { inherit lib pkgs config; };
in
if !(config.containers ? hass) then
  null
else
  {
    probe = probe.command {
      name = "home-assistant-automation";
      component = "automation";
      extraPackages = ps: [ ps.switchbot-api ];
      arguments = {
        config = { inherit (hass.config) automation input_boolean switchbot_remote; };
        custom_components = map (
          component: "${component}/custom_components/${component.domain}"
        ) hass.customComponents;
        switchbot_sources = probe.switchbotSources;
      };
    };
  }
