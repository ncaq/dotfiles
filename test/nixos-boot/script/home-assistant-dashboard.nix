# ダッシュボード(`nixos/host/seminar/home-assistant/dashboard`)のカードが、
# 宣言したエンティティを正しいIDで指していることを確認します。
#
# IDを変えたり打ち間違えたりしても、評価もビルドも通り、
# 画面のカードだけがエンティティを見つけられなくなります。
{
  lib,
  config,
  ...
}:
let
  inherit (config.containers.hass.config.services.home-assistant) lovelaceConfig;
  hass = config.containers.hass.config.services.home-assistant.config;

  # カードが値を出すエンティティと、押した時に操作するエンティティのID。
  collect =
    value:
    if lib.isList value then
      lib.concatMap collect value
    else if lib.isAttrs value then
      lib.concatLists (
        lib.mapAttrsToList (
          name: child:
          if
            lib.elem name [
              "entity"
              "entity_id"
            ]
          then
            lib.toList child
          # スクリプトは、IDがそのままアクションの名前になる。
          else if name == "perform_action" && lib.hasPrefix "script." child then
            [ child ]
          else
            collect child
        ) value
      )
    else
      [ ];
  referenced = lib.unique (collect lovelaceConfig);

  declared =
    map (entity: entity.default_entity_id) (
      lib.concatMap (block: lib.concatLists (lib.attrValues block)) hass.template
    )
    ++ map (id: "input_boolean.${id}") (lib.attrNames hass.input_boolean)
    ++ map (id: "script.${id}") (lib.attrNames hass.script)
    # 画面で決まるIDだが、宣言したエンティティの元として他でも使っている。
    ++ config.local.homeAssistant.hiddenEntities;

  # 宣言したエンティティと同じ種類で、IDが画面で決まるもの。
  external = [
    "sensor.flock_next_alarm"
    "sensor.flock_next_reminder"
    "sensor.flock_next_timer"
    "sensor.hubmini_matter_c8d3_humidity"
    "sensor.hubmini_matter_c8d3_temperature"
    "switch.rihinkurumu_regza_65x8900l"
    "switch.rihinkurumu_teisukuhureya_bdr_bdz_zw1800"
  ];

  # 1つも宣言していないので、IDが全て画面で決まる種類。
  externalDomains = [
    "button"
    "climate"
    "media_player"
    "vacuum"
    "weather"
  ];
  unknown = lib.filter (id: !lib.elem (lib.head (lib.splitString "." id)) externalDomains) (
    lib.subtractLists (declared ++ external) referenced
  );
  unused = lib.subtractLists referenced external;
in
if !(config.containers ? hass) then
  null
else
  assert lib.assertMsg (referenced != [ ]) "ダッシュボードがエンティティを1つも指していません";
  assert lib.assertMsg (
    unknown == [ ]
  ) "ダッシュボードが、宣言に無いエンティティを指しています: ${lib.concatStringsSep ", " unknown}";
  assert lib.assertMsg (
    unused == [ ]
  ) "ダッシュボードで使っていないエンティティが、除外の一覧に残っています: ${lib.concatStringsSep ", " unused}";
  null
