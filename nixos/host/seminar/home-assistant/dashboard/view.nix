/**
  ダッシュボードに並べるカード。

  カードには名前を必ず書く。
  書かないと画面で付けた機器の名前が出るが、
  それには部屋の持ち主の名前が入っていて、表示が他のカードと揃わない。
*/
{ homeAssistantCard, ... }:
let
  inherit (homeAssistantCard)
    airConditioner
    alexaRoutine
    dailyGraph
    heading
    infraredTile
    performOnTap
    remoteButton
    section
    tile
    whenAvailable
    withFeatures
    ;

  living = section [
    (heading "mdi:sofa" "リビング")
    (tile "温度" "sensor.living_temperature")
    (tile "湿度" "sensor.living_humidity")
    (infraredTile "ライト" "light.dining")
    (remoteButton "mdi:weather-night" "常夜灯" "switch.rihinkurumu_taininkunoraito")
    (tile "在室" "binary_sensor.dining_presence")
    (tile "照明の自動管理を止める" "input_boolean.auto_lighting_paused")
    (tile "換気扇" "switch.ventilation_fan")
    # 1段に2枚並び、常夜灯のボタンだけは2段分の高さがある。
    # ここまでで4段がちょうど埋まるので、テレビとレコーダーは同じ段に並ぶ。
    (infraredTile "テレビ" "switch.rihinkurumu_regza_65x8900l")
    (infraredTile "レコーダー" "switch.rihinkurumu_teisukuhureya_bdr_bdz_zw1800")
    (withFeatures [
      "media-player-playback"
      "media-player-volume-slider"
    ] (tile "Echo Dot" "media_player.flock"))
    (whenAvailable (tile "次のアラーム" "sensor.flock_next_alarm"))
    (whenAvailable (tile "次のタイマー" "sensor.flock_next_timer"))
    (whenAvailable (tile "次のリマインダー" "sensor.flock_next_reminder"))
    (alexaRoutine "mdi:weather-sunset-up" "おはよう" "Alexaの「おはよう」を実行しますか?" "button.ncaq_ncaq_net_ohayou")
    (alexaRoutine "mdi:exit-run" "出かけます" "照明、テレビ、エアコン、音楽をオフにしますか?"
      "button.ncaq_ncaq_net_chu_kakemasu_zhao_ming_terehi_eakon_yin_le_woohu"
    )
    (withFeatures [ "vacuum-commands" ] (tile "ロボット掃除機" "vacuum.rihinkurumu_roborock_qrevo_c"))
  ];

  ncaqRoom = section [
    (heading "mdi:desktop-tower-monitor" "ncaqの部屋")
    (tile "温度" "sensor.ncaq_room_temperature")
    (tile "湿度" "sensor.ncaq_room_humidity")
    (tile "CO2" "sensor.ncaq_room_co2")
    (tile "ドア" "binary_sensor.ncaq_room_door")
    (infraredTile "ライト" "light.ncaq_room")
    (remoteButton "mdi:monitor-shimmer" "パソコンくっきり" "switch.ncaq_room_light")
    (tile "在室" "binary_sensor.ncaq_room_presence")
    (performOnTap "script.wake_bullet" { } (tile "bulletを起動" "script.wake_bullet"))
    (airConditioner "climate.ncaq_room_air_conditioner")
    (withFeatures [ "fan-speed" "fan-oscillate" ] (tile "サーキュレーター" "fan.ncaq_room_circulator"))
  ];

  hankyuRoom = section [
    (heading "mdi:bed" "hankyuの部屋")
    (tile "温度" "sensor.hubmini_matter_c8d3_temperature")
    (tile "湿度" "sensor.hubmini_matter_c8d3_humidity")
    (infraredTile "ライト" "light.hankyu_room")
    (airConditioner "climate.hankyu_room_air_conditioner")
  ];

  trend = section [
    (heading "mdi:chart-line" "天気と推移")
    {
      type = "weather-forecast";
      entity = "weather.zi_zhai";
      name = "天気";
      forecast_type = "daily";
    }
    (dailyGraph "CO2" [
      {
        name = "ncaqの部屋";
        entity = "sensor.ncaq_room_co2";
      }
    ])
    (dailyGraph "温度" [
      {
        name = "リビング";
        entity = "sensor.living_temperature";
      }
      {
        name = "ncaqの部屋";
        entity = "sensor.ncaq_room_temperature";
      }
      {
        name = "hankyuの部屋";
        entity = "sensor.hubmini_matter_c8d3_temperature";
      }
    ])
  ];
in
{
  containers.hass.config.services.home-assistant.lovelaceConfig = {
    title = "自宅";
    views = [
      {
        title = "自宅";
        path = "home";
        type = "sections";
        max_columns = 4;
        sections = [
          living
          ncaqRoom
          hankyuRoom
          trend
        ];
      }
    ];
  };
}
