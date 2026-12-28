/**
  Home Assistantの自動化。

  画面で作ったものは`container.nix`の`automation ui`が別に読み込むので、ここに書いたものと並んで動く。
  ここに書いたものは画面では編集できないが、一時的に止めることはできる。

  SwitchBotの機器は`switchbot-fallback.nix`のまとめたエンティティで扱う。
  赤外線の照明はクラウドの統合にしか無いので、そのエンティティを直に使う。
*/
_:
let
  co2 = "sensor.ncaq_room_co2";
  presence = "binary_sensor.ncaq_room_presence";
  door = "binary_sensor.ncaq_room_door";
  ventilationFan = "switch.ventilation_fan";
  circulator = "fan.ncaq_room_circulator";
  light = "switch.ncaq_room_light";

  # 今の状態を条件にして操作を省くことはしない。
  # ボットは壁のスイッチを指で押すだけなので、
  # 人が手でスイッチを押すと、状態が実際の換気扇と食い違う。
  turn = service: entity_id: [
    {
      action = service;
      target = { inherit entity_id; };
    }
  ];

  # センサーが途切れて戻っただけの時に、手で変えたサーキュレーターを動かさないように、
  # 変わる前の状態も指定する。
  doorChanged = from: to: [
    {
      trigger = "state";
      entity_id = door;
      inherit from to;
    }
  ];
in
{
  containers.hass.config.services.home-assistant.config.automation = [
    {
      id = "ventilation_on_high_co2";
      alias = "CO2上昇時、換気扇をオン";
      triggers = [
        {
          trigger = "numeric_state";
          entity_id = co2;
          above = 1000;
        }
      ];
      actions = turn "switch.turn_on" ventilationFan;
    }
    {
      id = "ventilation_off_low_co2_present";
      alias = "CO2低下時、人が居る時換気扇をオフ";
      triggers = [
        {
          trigger = "numeric_state";
          entity_id = co2;
          below = 800;
        }
      ];
      conditions = [
        {
          condition = "state";
          entity_id = presence;
          state = "on";
        }
      ];
      actions = turn "switch.turn_off" ventilationFan;
    }
    {
      # 人が居ない間は換気扇の音を気にしなくてよいので、外気に近い値まで下げる。
      id = "ventilation_off_very_low_co2";
      alias = "CO2十分に低下時、換気扇をオフ";
      triggers = [
        {
          trigger = "numeric_state";
          entity_id = co2;
          below = 500;
        }
      ];
      actions = turn "switch.turn_off" ventilationFan;
    }
    {
      id = "circulator_on_door_open";
      alias = "ncaqの部屋のドアが開いた時、サーキュレーターをオン";
      triggers = doorChanged "off" "on";
      actions = turn "fan.turn_on" circulator;
    }
    {
      id = "circulator_off_door_closed";
      alias = "ncaqの部屋のドアが閉まった時、サーキュレーターをオフ";
      triggers = doorChanged "on" "off";
      actions = turn "fan.turn_off" circulator;
    }
    {
      id = "good_morning_ncaq";
      alias = "おはよう ncaq";
      triggers = [
        {
          trigger = "time";
          at = "10:00:00";
        }
      ];
      conditions = [
        {
          condition = "state";
          entity_id = presence;
          state = "on";
        }
      ];
      actions = [
        {
          action = "switchbot_remote.press_button";
          data = {
            entity_id = light;
            button = "パソコンくっきり";
          };
        }
      ];
    }
  ];
}
