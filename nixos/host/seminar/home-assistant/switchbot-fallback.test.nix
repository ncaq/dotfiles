# SwitchBotのBluetoothとクラウドをまとめたエンティティ(`switchbot-fallback.nix`)が、
# 実機と同じ版のHome Assistantの中で、途切れた時に切り替わることを確認します。
{
  lib,
  runCommand,
  seminar,
}:
let
  probe = import ./test/probe.nix { inherit lib runCommand seminar; };
  sources = probe.switchbotSources;
in
assert lib.assertMsg (sources != { }) "まとめたエンティティがありません";
probe.check {
  name = "switchbot-fallback";
  # `sensor`は記録のための依存が無いと読み込めません。
  component = "sensor";
  arguments = {
    inherit (probe.hass.config) template;
    inherit sources;
  };
}
