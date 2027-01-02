/**
  宣言にアイコンを書けないエンティティのアイコン。

  画面から追加した統合のエンティティと自動化が当たる。
  自動化は宣言しているが、自動化の設定にはアイコンの項目が無い。
  テンプレートやヘルパーやスクリプトのように宣言にアイコンを書けるものは、それぞれの宣言に書く。

  エンティティのIDは画面で決まる。
  IDが合わなくなっても、評価もビルドも通り、アイコンが既定に戻るだけになる。
  画面でエンティティに付けたアイコンは、ここの値より優先される。
*/
_:
let
  airConditioner = "mdi:air-conditioner";

  # 既定のアイコンは、どの機器でも同じスイッチやサーモスタットや時計の形になる。
  devices = {
    "switch.living_tv" = "mdi:television";
    "switch.living_recorder" = "mdi:disc-player";
    "climate.ncaq_room_air_conditioner" = airConditioner;
    "climate.hankyu_room_air_conditioner" = airConditioner;
    "switch.ncaq_room_air_conditioner" = airConditioner;
    "switch.hankyu_room_air_conditioner" = airConditioner;
    "switch.hankyu_room_circulator" = "mdi:fan";
    "sensor.flock_next_alarm" = "mdi:alarm";
    "sensor.flock_next_timer" = "mdi:timer-outline";
    "sensor.flock_next_reminder" = "mdi:reminder";
  };

  # 既定のアイコンは全てロボットの形で、一覧で見分けられない。
  # 動かす機器の形にして、同じ機器を動かすものは、きっかけか向きで分ける。
  automations = {
    "automation.circulator_on_door_open" = "mdi:door-open";
    "automation.circulator_off_door_closed" = "mdi:door-closed";
    "automation.good_morning_ncaq" = "mdi:weather-sunset-up";
    "automation.ncaq_room_heating" = "mdi:thermostat-auto";
    "automation.ncaq_room_heating_off_away" = "mdi:home-export-outline";
    "automation.living_light_on_presence" = "mdi:lightbulb-auto";
    "automation.living_light_dim_absence" = "mdi:lightbulb-night";
    "automation.all_lights_on_button" = "mdi:lightbulb-group";
    "automation.auto_lighting_button" = "mdi:motion-play-outline";
    "automation.ventilation_on_high_co2" = "mdi:fan-chevron-up";
    "automation.ventilation_off_low_co2_present" = "mdi:fan-chevron-down";
    "automation.ventilation_off_very_low_co2" = "mdi:fan-off";
  };
in
{
  containers.hass.config.services.home-assistant.config.homeassistant.customize = builtins.mapAttrs (
    _: icon: { inherit icon; }) (devices // automations);
}
