# ncaqの部屋のドアが開いている間だけ、サーキュレーターを回す自動化。
{ homeAssistantAutomation, ... }:
let
  inherit (homeAssistantAutomation) act;
  circulator = "fan.ncaq_room_circulator";

  # センサーが途切れて戻っただけの時に、手で変えたサーキュレーターを動かさないように、
  # 変わる前の状態も指定する。
  doorChanged = from: to: {
    trigger = "state";
    entity_id = "binary_sensor.ncaq_room_door";
    inherit from to;
  };
in
{
  containers.hass.config.services.home-assistant.config.automation = [
    {
      id = "circulator_on_door_open";
      alias = "ncaqの部屋のドアが開いた時、サーキュレーターをオン";
      triggers = [ (doorChanged "off" "on") ];
      actions = [ (act "fan.turn_on" circulator) ];
    }
    {
      id = "circulator_off_door_closed";
      alias = "ncaqの部屋のドアが閉まった時、サーキュレーターをオフ";
      triggers = [ (doorChanged "on" "off") ];
      actions = [ (act "fan.turn_off" circulator) ];
    }
  ];
}
