# SwitchBotのBluetoothとクラウドをまとめたエンティティ(`nixos/host/seminar/home-assistant/switchbot-fallback.nix`)が、
# 実機と同じ版のHome Assistantの中で、途切れた時に切り替わることを確認します。
{
  lib,
  pkgs,
  config,
  ...
}:
let
  probe = import ../home-assistant-probe.nix { inherit lib pkgs config; };
  sources = probe.switchbotSources;
in
if !(config.containers ? hass) then
  null
else
  assert lib.assertMsg (sources != { }) "まとめたエンティティがありません";
  {
    probe = probe.command {
      name = "home-assistant-switchbot";
      # `sensor`は記録のための依存が無いと読み込めない。
      component = "sensor";
      arguments = {
        inherit (config.containers.hass.config.services.home-assistant.config) template;
        inherit sources;
      };
    };
  }
