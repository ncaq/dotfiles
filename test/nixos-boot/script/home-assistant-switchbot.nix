# SwitchBotのBluetoothとクラウドをまとめたエンティティ(`nixos/host/seminar/home-assistant/switchbot-fallback.nix`)が、
# 実機と同じ版のHome Assistantの中で、途切れた時に切り替わることを確認します。
# テンプレートは文字列なので、書き間違えても評価とビルドは通り、
# Home Assistantもログに書くだけで動き続けます。
#
# テストVMには機器もクラウドのアカウントも無いので、
# 動いているコンテナのHome Assistantは使わずに、
# 同じパッケージを別に起動して、元のエンティティの状態を書き込みます。
{
  lib,
  pkgs,
  config,
  ...
}:
let
  hass = config.containers.hass.config.services.home-assistant;
  python = hass.finalPackage.python3Packages.python.withPackages (
    ps:
    [ (ps.toPythonModule hass.finalPackage) ]
    # `sensor`は記録のための依存が無いと読み込めない。
    ++ hass.finalPackage.getPackages "sensor" ps
  );
  inherit (hass.config) template;
  # まとめたエンティティのIDから、元の2つのエンティティのIDへの対応。
  sources = lib.listToAttrs (
    lib.concatMap (
      block:
      map (
        entity:
        lib.nameValuePair entity.default_entity_id (
          lib.match ".*has_value\\('([^']+)'\\) or has_value\\('([^']+)'\\).*" entity.availability
        )
      ) (lib.concatLists (lib.attrValues block))
    ) template
  );
  arguments = pkgs.writeText "home-assistant-switchbot.json" (
    builtins.toJSON { inherit template sources; }
  );
  probe = pkgs.writeText "home-assistant-switchbot-probe.py" (
    builtins.readFile ./home-assistant-switchbot.probe.py
  );
in
if !(config.containers ? hass) then
  null
else
  assert lib.assertMsg (sources != { }) "まとめたエンティティがありません";
  {
    probe = "${lib.getExe' python "python3"} ${probe} ${arguments}";
  }
