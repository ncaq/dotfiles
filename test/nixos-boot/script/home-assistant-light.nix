# 赤外線の照明のライトのエンティティ(`nixos/host/seminar/home-assistant/light.nix`)が、
# 実機と同じ版のHome Assistantの中で、元のスイッチの状態を映して操作を送ることを確認します。
{
  lib,
  pkgs,
  config,
  ...
}:
let
  probe = import ../home-assistant-probe.nix { inherit lib pkgs config; };
  inherit (config.containers.hass.config.services.home-assistant.config) template;
  lights = lib.concatMap (block: block.light or [ ]) template;
in
if !(config.containers ? hass) then
  null
else
  assert lib.assertMsg (lights != [ ]) "赤外線の照明のエンティティがありません";
  {
    probe = probe.command {
      name = "home-assistant-light";
      component = "light";
      arguments = {
        inherit template;
        sources = lib.listToAttrs (
          map (
            light: lib.nameValuePair light.default_entity_id (lib.head light.turn_on).target.entity_id
          ) lights
        );
      };
    };
  }
