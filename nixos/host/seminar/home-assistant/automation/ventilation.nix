# ncaqの部屋のCO2の濃度で、換気扇を回したり止めたりする自動化。
{ homeAssistantAutomation, ... }:
let
  inherit (homeAssistantAutomation) act stateIs;

  # 濃度がしきい値を跨いだ時に1度だけ動く。
  # センサーが途切れて戻った時も、しきい値の先に居れば動く。
  # 手で変えた換気扇を上書きすることになるが、
  # 途切れている間にしきい値を跨いでも、換気を始めたり止めたりし損ねない方を取る。
  co2Crosses =
    threshold:
    {
      trigger = "numeric_state";
      entity_id = "sensor.ncaq_room_co2";
    }
    // threshold;

  # 今の状態を条件にして操作を省くことはしない。
  # ボットは壁のスイッチを指で押すだけなので、
  # 人が手でスイッチを押すと、状態が実際の換気扇と食い違う。
  turn = state: act "switch.turn_${state}" "switch.ventilation_fan";
in
{
  containers.hass.config.services.home-assistant.config.automation = [
    {
      id = "ventilation_on_high_co2";
      alias = "CO2上昇時、換気扇をオン";
      triggers = [ (co2Crosses { above = 1000; }) ];
      actions = [ (turn "on") ];
    }
    {
      id = "ventilation_off_low_co2_present";
      alias = "CO2低下時、人が居る時換気扇をオフ";
      triggers = [ (co2Crosses { below = 800; }) ];
      conditions = [ (stateIs "binary_sensor.ncaq_room_presence" "on") ];
      actions = [ (turn "off") ];
    }
    {
      # 人が居ない間は換気扇の音を気にしなくてよいので、外気に近い値まで下げる。
      id = "ventilation_off_very_low_co2";
      alias = "CO2十分に低下時、換気扇をオフ";
      triggers = [ (co2Crosses { below = 500; }) ];
      actions = [ (turn "off") ];
    }
  ];
}
