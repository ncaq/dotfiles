# Home Assistantの自動化(`nixos/host/seminar/home-assistant`の`automation.nix`と`lighting.nix`)と、
# それが使う赤外線のリモコンのアクション(`switchbot-remote.nix`)が、
# 実機と同じ版のHome Assistantの中で、決めた値と順序の時にだけ操作を送ることを確認します。
# 書き間違えても評価とビルドは通り、
# Home Assistantもログに書くだけで動き続けます。
#
# テストVMには機器が無いので、
# 動いているコンテナのHome Assistantは使わずに、
# 同じパッケージを別に起動して、センサーの状態を書き込みます。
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
    [
      (ps.toPythonModule hass.finalPackage)
      ps.switchbot-api
    ]
    ++ hass.finalPackage.getPackages "automation" ps
  );
  arguments = pkgs.writeText "home-assistant-automation.json" (
    builtins.toJSON {
      inherit (hass.config) automation input_boolean;
      custom_components = map (
        component: "${component}/custom_components/${component.domain}"
      ) hass.customComponents;
      # 自動化が使うエンティティの名前が、まとめたものか、その元のものかを確かめるためのもの。
      entities = lib.concatMap (
        block:
        lib.concatMap (
          entity:
          [ entity.default_entity_id ]
          ++ lib.match ".*has_value\\('([^']+)'\\) or has_value\\('([^']+)'\\).*" entity.availability
        ) (lib.concatLists (lib.attrValues block))
      ) hass.config.template;
    }
  );
  probe = pkgs.writeText "home-assistant-automation-probe.py" (
    builtins.readFile ./home-assistant-automation.probe.py
  );
in
if !(config.containers ? hass) then
  null
else
  { probe = "${lib.getExe' python "python3"} ${probe} ${arguments}"; }
