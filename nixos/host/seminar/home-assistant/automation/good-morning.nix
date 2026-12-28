# 朝に、ncaqが部屋に居れば照明を点ける自動化。
{ homeAssistantAutomation, ... }:
let
  inherit (homeAssistantAutomation) pressRemoteButton stateIs;
in
{
  containers.hass.config.services.home-assistant.config.automation = [
    {
      id = "good_morning_ncaq";
      alias = "おはよう ncaq";
      triggers = [
        {
          trigger = "time";
          at = "10:00:00";
        }
      ];
      conditions = [ (stateIs "binary_sensor.ncaq_room_presence" "on") ];
      actions = [ (pressRemoteButton "switch.ncaq_room_light" "パソコンくっきり") ];
    }
  ];
}
