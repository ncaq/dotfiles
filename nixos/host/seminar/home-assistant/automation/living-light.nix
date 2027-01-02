/**
  リビングの照明を人の居る間だけ点ける自動化と、それをハブ3のボタンで止める切り替え。

  ボタンは、SwitchBotのアプリのハブ3のMatterの設定で作った仮想ボタンで、
  ハブ3の画面でダイヤルを回して選んで押す。
  ハブ3の画面で押したSwitchBotのシーンは、APIからもMatterからもHome Assistantに伝わらない。

  ボタンのエンティティのIDは、作った順の番号の付いたものから、画面で役割の名前に変えておく。
*/
{ homeAssistantAutomation, ... }:
let
  inherit (homeAssistantAutomation) act pressRemoteButton stateIs;

  presence = "binary_sensor.living_presence";
  light = "switch.living_light";
  paused = "input_boolean.auto_lighting_paused";

  # ハブ3は`switchbot-fallback.nix`のまとめたエンティティを使わずに、両方の値を見る。
  # Bluetoothは短い間の変化を取りこぼすことがあり、
  # クラウドは通知が届かなくなると古い値のまま止まる。
  # 片方でも暗ければ点けて構わないのは、点いている時に全灯を送り直しても何も変わらないため。
  hubMotions = [
    "binary_sensor.living_hub3_bluetooth_motion"
    "binary_sensor.living_hub3_cloud_motion"
  ];
  hubLightLevels = [
    "sensor.living_hub3_bluetooth_light_level"
    "sensor.living_hub3_cloud_light_level"
  ];

  # 明るさは整数の段階なので、その段階以下という条件を、次の段階未満として書く。
  atMost = level: entity_id: {
    condition = "numeric_state";
    inherit entity_id;
    below = level + 1;
  };

  notPaused = stateIs paused "off";

  # アプリで「全灯」と表示されるボタンは、名前では押せずにAPIに拒否される。
  # この照明では、リモコンの種類を問わずに送れるオンが同じ全灯になる。
  turnOnFull = act "switch.turn_on" light;

  # ボタンのエンティティの状態は、最後に押された時刻になる。
  # 機器が途切れて戻った時に、前に押された時刻へ戻る変化は除く。
  # 一度も押されていない間は`unknown`なので、そこからの変化は最初に押されたものとして受け取る。
  pressed = entity_id: {
    trigger = "state";
    inherit entity_id;
    not_from = [ "unavailable" ];
    not_to = [
      "unavailable"
      "unknown"
    ];
  };
in
{
  containers.hass.config.services.home-assistant.config = {
    # `initial`を書かないと、再起動しても前の状態を引き継ぐ。
    # 最初の状態はオフなので、自動管理が動いている方をオフにする。
    input_boolean.auto_lighting_paused = {
      name = "照明の自動管理を止める";
      # オンの時に色が付くので、照明が消えた形ではなく、止めている形にする。
      icon = "mdi:motion-pause-outline";
    };

    # 点ける方も暗くする方も、センサーの変わる前の状態は指定しないので、途切れて戻った時にも動く。
    # 指定すると、5分を待つ途中で途切れた時に、誰も居ないのに全灯のまま残る。
    # 人が居て暗ければ全灯に、居なければ常夜灯にするのが目的なので、送り直してもそこへ近付くだけになる。
    # 手で変えた照明は、途切れなくても人の出入りや動きで同じように変わる。
    automation = [
      {
        id = "living_light_on_presence";
        alias = "リビング電気自動オン";
        triggers = [
          {
            trigger = "state";
            entity_id = hubMotions ++ [ presence ];
            to = "on";
          }
        ];
        conditions = [
          notPaused
          {
            condition = "or";
            conditions = map (atMost 3) hubLightLevels;
          }
          (atMost 13 "sensor.living_presence_light_level")
        ];
        actions = [ turnOnFull ];
      }
      {
        id = "living_light_dim_absence";
        alias = "リビング電気自動常夜灯";
        triggers = [
          {
            trigger = "state";
            entity_id = presence;
            to = "off";
            for.minutes = 5;
          }
        ];
        conditions = [ notPaused ];
        actions = [ (pressRemoteButton light "常夜灯") ];
      }
      {
        id = "all_lights_on_button";
        alias = "照明全点灯";
        triggers = [ (pressed "event.hub3_all_lights_button") ];
        actions = [
          # 照明を送る途中で失敗しても、自動管理は止まっているように、先に止める。
          (act "input_boolean.turn_on" paused)
          # 点けるのはハブ3のある部屋だけで、それぞれの個室の照明には触らない。
          turnOnFull
        ];
      }
      {
        id = "auto_lighting_button";
        alias = "照明自動管理";
        triggers = [ (pressed "event.hub3_auto_lighting_button") ];
        actions = [ (act "input_boolean.turn_off" paused) ];
      }
    ];
  };
}
