/**
  SwitchBotの、Bluetoothとクラウドの両方で繋いだ機器を、1組のエンティティにまとめる。

  Home Assistantの機器は1つの統合だけに属するので、機器そのものはまとめられない。
  Bluetoothが使える間はBluetoothを、途切れている間だけクラウドを使うエンティティを別に作る。

  Bluetoothを優先するのは、クラウドの値が10分ごとにしか更新されず、電池の残量なども粗いため。
  Home Assistantのグループにまとめないのは、
  オンとオフのグループがどちらかがオンならオンになって、クラウドの古い値に引きずられ、
  操作も両方へ送ってしまうため。

  元のエンティティのIDは画面で決まる。
  Home Assistantが機器と部屋の名前から付けたIDには部屋の持ち主の名前が入るので、
  `ncaq_`で始まるものは画面で変えておく。
  まとめた元のエンティティは、起動する前に隠す。
  画面で表示に戻しても、次に起動した時にまた隠れる。
*/
{ lib, config, ... }:
let
  inherit (config.local.homeAssistant) updateExistingStorage;

  # Bluetoothのエンティティの値が分からない間だけ、クラウドのエンティティのIDになる式。
  # 電波が途切れると、Bluetoothのエンティティは利用不可になる。
  activeOf = { bluetooth, cloud }: "('${bluetooth}' if has_value('${bluetooth}') else '${cloud}')";

  # どの種類のエンティティにも共通する項目。
  mkEntity =
    domain: id:
    {
      name,
      bluetooth,
      cloud,
      ...
    }@entity:
    {
      inherit name;
      unique_id = "switchbot_fallback_${id}";
      default_entity_id = "${domain}.${id}";
      state = "{{ states(${activeOf { inherit bluetooth cloud; }}) }}";
      availability = "{{ has_value('${bluetooth}') or has_value('${cloud}') }}";
    }
    // removeAttrs entity [
      "bluetooth"
      "cloud"
    ];

  mkEntities = domain: lib.mapAttrsToList (mkEntity domain);

  measurement = device_class: unit_of_measurement: {
    inherit device_class unit_of_measurement;
    state_class = "measurement";
  };
  carbonDioxide = measurement "carbon_dioxide" "ppm";
  temperature = measurement "temperature" "°C";
  humidity = measurement "humidity" "%";
  # SwitchBotの独自の段階で、単位は無い。
  lightLevel = {
    icon = "mdi:brightness-5";
    state_class = "measurement";
  };

  sensors = {
    ncaq_room_co2 = carbonDioxide // {
      name = "ncaqの部屋 CO2";
      bluetooth = "sensor.meter_pro_co2_82d2_carbon_dioxide";
      cloud = "sensor.ncaq_meter_cloud_carbon_dioxide";
    };
    ncaq_room_temperature = temperature // {
      name = "ncaqの部屋 温度";
      bluetooth = "sensor.meter_pro_co2_82d2_temperature";
      cloud = "sensor.ncaq_meter_cloud_temperature";
    };
    ncaq_room_humidity = humidity // {
      name = "ncaqの部屋 湿度";
      bluetooth = "sensor.meter_pro_co2_82d2_humidity";
      cloud = "sensor.ncaq_meter_cloud_humidity";
    };
    ncaq_room_light_level = lightLevel // {
      name = "ncaqの部屋 明るさ";
      bluetooth = "sensor.presence_sensor_7332_light_level";
      cloud = "sensor.ncaq_presence_cloud_light_level";
    };
    living_temperature = temperature // {
      name = "リビング 温度";
      bluetooth = "sensor.rihinkurumu_hub3_8a47_temperature";
      cloud = "sensor.rihinkurumu_hahu3_temperature";
    };
    living_humidity = humidity // {
      name = "リビング 湿度";
      bluetooth = "sensor.rihinkurumu_hub3_8a47_humidity";
      cloud = "sensor.rihinkurumu_hahu3_humidity";
    };
    living_light_level = lightLevel // {
      name = "リビング 明るさ";
      bluetooth = "sensor.rihinkurumu_hub3_8a47_light_level";
      cloud = "sensor.rihinkurumu_hahu3_light_level";
    };
    dining_light_level = lightLevel // {
      name = "ダイニング 明るさ";
      bluetooth = "sensor.presence_sensor_105a_light_level";
      cloud = "sensor.rihinkurumu_taininkunoren_gan_sensapro_light_level";
    };
  };

  binarySensors = {
    ncaq_room_presence = {
      name = "ncaqの部屋 在室";
      device_class = "occupancy";
      bluetooth = "binary_sensor.presence_sensor_7332_occupancy";
      cloud = "binary_sensor.ncaq_presence_cloud";
    };
    ncaq_room_door = {
      name = "ncaqの部屋 ドア";
      device_class = "door";
      bluetooth = "binary_sensor.contact_sensor_e926";
      cloud = "binary_sensor.ncaq_door_cloud_opening";
    };
    ncaq_room_door_motion = {
      name = "ncaqの部屋 ドアの前の動き";
      device_class = "motion";
      bluetooth = "binary_sensor.contact_sensor_e926_motion";
      cloud = "binary_sensor.ncaq_door_cloud_motion";
    };
    ncaq_room_door_light = {
      name = "ncaqの部屋 ドアの前の明かり";
      device_class = "light";
      bluetooth = "binary_sensor.contact_sensor_e926_light";
      cloud = "binary_sensor.ncaq_door_cloud_light";
    };
    living_motion = {
      name = "リビング 動き";
      device_class = "motion";
      bluetooth = "binary_sensor.rihinkurumu_hub3_8a47_motion";
      cloud = "binary_sensor.rihinkurumu_hahu3_motion";
    };
    dining_presence = {
      name = "ダイニング 在室";
      device_class = "occupancy";
      bluetooth = "binary_sensor.presence_sensor_105a_occupancy";
      cloud = "binary_sensor.rihinkurumu_taininkunoren_gan_sensapro_motion";
    };
  };

  # 今使っている方にだけ操作を送る。
  callActive = source: action: data: [
    (
      {
        inherit action;
        target.entity_id = "{{ ${activeOf source} }}";
      }
      // lib.optionalAttrs (data != { }) { inherit data; }
    )
  ];

  ventilation = {
    bluetooth = "switch.bot_5740";
    cloud = "switch.rihinkurumu_hotuto_huan_qi_shan";
  };
  switches.ventilation_fan = ventilation // {
    name = "換気扇";
    turn_on = callActive ventilation "switch.turn_on" { };
    turn_off = callActive ventilation "switch.turn_off" { };
  };

  circulator = {
    bluetooth = "fan.ncaq_circulator_bluetooth";
    cloud = "fan.ncaq_circulator_cloud";
  };
  fans.ncaq_room_circulator = circulator // {
    name = "ncaqの部屋 サーキュレーター";
    turn_on = callActive circulator "fan.turn_on" { };
    turn_off = callActive circulator "fan.turn_off" { };
    # クラウドは、直接風のモードで動いている間しか風量を持たない。
    percentage = "{{ state_attr(${activeOf circulator}, 'percentage') | int(0) }}";
    set_percentage = callActive circulator "fan.set_percentage" { percentage = "{{ percentage }}"; };
    # モードの名前はBluetoothのものに揃える。
    # クラウドは`normal`を`direct`と呼び、`custom_natural`を持たない。
    preset_modes = [
      "normal"
      "natural"
      "sleep"
      "baby"
      "custom_natural"
    ];
    preset_mode = "{% set mode = state_attr(${activeOf circulator}, 'preset_mode') %}{{ 'normal' if mode == 'direct' else mode }}";
    set_preset_mode = callActive circulator "fan.set_preset_mode" {
      preset_mode =
        "{{ preset_mode if has_value('${circulator.bluetooth}')"
        + " else {'normal': 'direct', 'custom_natural': 'natural'}.get(preset_mode, preset_mode) }}";
    };
    # 首振りはBluetoothでしか操作できない。
    oscillating = "{{ state_attr('${circulator.bluetooth}', 'oscillating') | bool(false) }}";
    set_oscillating = [
      {
        action = "fan.oscillate";
        target.entity_id = circulator.bluetooth;
        data.oscillating = "{{ oscillating }}";
      }
    ];
  };

  sourceIds =
    lib.concatMap
      (entity: [
        entity.bluetooth
        entity.cloud
      ])
      (
        lib.concatMap lib.attrValues [
          sensors
          binarySensors
          switches
          fans
        ]
      );
in
{
  containers.hass.config =
    { lib, pkgs, ... }:
    let
      # 統合が自分で隠したものは、その記録を残すために触らない。
      hideSources = pkgs.writeText "home-assistant-hide-switchbot-sources.jq" ''
        (
          .data.entities[]?
          | select(.hidden_by == null and (.entity_id | IN(${builtins.toJSON sourceIds}[])))
          | .hidden_by
        ) = "user"
      '';
    in
    {
      services.home-assistant.config.template = [
        {
          sensor = mkEntities "sensor" sensors;
          binary_sensor = mkEntities "binary_sensor" binarySensors;
          switch = mkEntities "switch" switches;
          fan = mkEntities "fan" fans;
        }
      ];
      systemd.services.home-assistant.preStart = ''
        ${lib.getExe updateExistingStorage} core.entity_registry --from-file ${hideSources}
      '';
    };
}
