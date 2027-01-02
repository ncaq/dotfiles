/**
  人の居る場所の温度計の値が目標に近付くように、ncaqの部屋の暖房の設定温度を動かす自動化と、
  出かけた時にその暖房を止める自動化。

  リビングにはエアコンが無く、ドアを開けてncaqの部屋の暖房で暖める。

  エアコンの設定温度は本体の近くの温度を基準にしているので、人の居る場所の温度とは数度ずれる。
  ずれの大きさはPCの発熱や外の気温で変わるので、決まった値を足し引きせずに、
  温度計の値と目標の差を見て、設定温度を少しずつ動かす。

  `generic_thermostat`の統合を使わないのは、暖房をオンとオフでしか操作できないため。
  エアコンは自分で出力を調節するので、点けたり消したりするより、動かし続けて設定温度を変える方が向いている。
*/
{ homeAssistantAutomation, ... }:
let
  inherit (homeAssistantAutomation) act stateIs;

  airConditioner = "climate.ncaq_room_air_conditioner";
  roomPresence = "binary_sensor.ncaq_room_presence";
  roomTemperature = "sensor.ncaq_room_temperature";
  livingTemperature = "sensor.living_temperature";
  lightLevel = "sensor.ncaq_room_light_level";

  # ncaqが家に居るかどうかを、持ち歩くスマートフォンの位置で見る。
  # `person`を使わないのは、家に置いたタブレットの粗い位置でも外出になることがあるため。
  phone = "device_tracker.paint_android_galaxy_z_fold7";

  # 止まっている時や冷房の時には触らない。
  isHeating = stateIs airConditioner "heat";

  # 寝る時刻は決まっていないので、寝ているかどうかは時刻ではなく部屋の暗さで決める。
  # 照明が点いている時の明るさは11で、
  # 消してもドアが開いていてリビングの明かりが入る時は2なので、その間を境目にする。
  # 明るさが分からない間は、起きているものとして扱う。
  # 照明を消してリビングに居ることもあるので、部屋に居る時だけ寝ているものとする。
  asleepLightLevel = 5;

  # 設定温度を目標から離してよい幅。
  # PCの発熱だけで目標を超えている間に設定温度を下げ続けると、
  # 発熱が無くなってから暖房が効き始めるまでに時間がかかる。
  # 温度計の値が古いまま止まった時に、暖め過ぎないための上限でもある。
  settingRange = 4;

  # エアコンが受け付ける設定温度の下限。
  minSetting = 16;

  # 目標は画面でも変えられる。
  # `initial`を書いているので、再起動するとここに書いた値へ戻る。
  # 書かないと、最初の値が`min`になる。
  mkTarget = icon: name: initial: {
    inherit icon name initial;
    min = 18;
    max = 26;
    step = 0.5;
    unit_of_measurement = "°C";
  };
in
{
  containers.hass.config.services.home-assistant.config = {
    input_number = {
      # 並べた時にどちらの目標かを形で見分けられるように、昼と夜のアイコンにする。
      ncaq_room_awake_temperature = mkTarget "mdi:weather-sunny" "ncaqの部屋 起きている時の目標温度" 22;
      ncaq_room_asleep_temperature = mkTarget "mdi:weather-night" "ncaqの部屋 寝ている時の目標温度" 19;
    };

    automation = [
      {
        id = "ncaq_room_heating";
        alias = "ncaqの居る場所の温度に合わせて、暖房の設定温度を調節";
        # 設定温度を変えてから部屋の温度が変わるまでには時間がかかる。
        # 間隔を短くすると、効果が出る前に次の変更を重ねて行き過ぎる。
        triggers = [
          {
            trigger = "time_pattern";
            minutes = "/15";
          }
        ];
        conditions = [
          # 設定温度を送ると、本当は止まっているエアコンも動き出す。
          # Alexaや手元のリモコンで止めたことはHome Assistantに伝わらず、暖房のままに見えるので、
          # 家に居る間にそうやって止めると、次に設定温度を変える時に動き出す。
          # 家に居る間は、エアコンのカードのようなHome Assistantを通る方法で止める。
          # ダッシュボードの「出かけます」はAlexaに止めさせるので、これには当たらない。
          isHeating
          (stateIs phone "home")
          # スマートフォンの位置は遅れて変わるので、出かけた直後に送らないように、人が居ることも見る。
          {
            condition = "or";
            conditions = [
              (stateIs roomPresence "on")
              (stateIs "binary_sensor.living_presence" "on")
            ];
          }
        ];
        actions = [
          # 前の変数を使うものがあるので、1つずつ分けて順番を保つ。
          # 1つの属性集合に並べると、名前の順に並び替わる。
          { variables.in_room = "{{ is_state('${roomPresence}', 'on') }}"; }
          {
            variables.asleep = "{{ in_room and has_value('${lightLevel}') and states('${lightLevel}') | float <= ${toString asleepLightLevel} }}";
          }
          # ドアが閉まっているとリビングは暖まらず、部屋だけが暑くなるので、部屋の温度計を使う。
          {
            variables.thermometer = "{{ '${livingTemperature}' if not in_room and is_state('binary_sensor.ncaq_room_door', 'on') and has_value('${livingTemperature}') else '${roomTemperature}' }}";
          }
          {
            condition = "template";
            value_template = "{{ has_value(thermometer) }}";
          }
          {
            variables.target = "{{ states('input_number.ncaq_room_asleep_temperature' if asleep else 'input_number.ncaq_room_awake_temperature') | float }}";
          }
          # 小数点以下は0の方へ切り捨てるので、目標との差が1度未満なら動かさない。
          # エアコンは設定を受け取るたびに音を鳴らすので、寝ている間に細かく送らないためでもある。
          {
            variables.step = "{{ [[(target - states(thermometer) | float) | int, -2] | max, 2] | min }}";
          }
          { variables.current = "{{ state_attr('${airConditioner}', 'temperature') }}"; }
          # 起きている時と寝ている時の目標が切り替わると、今の設定温度が目標から離れ過ぎていることがある。
          # そこから一度に戻すと、暑いのに設定温度を上げるような逆向きの変更になる。
          # 今の設定温度までは許して、温度計の値との差に応じて少しずつ戻す。
          {
            variables.lowest = "{{ [[current, target - ${toString settingRange}] | min, ${toString minSetting}] | max }}";
          }
          { variables.highest = "{{ [current, target + ${toString settingRange}] | max }}"; }
          { variables.setting = "{{ [[current + step, lowest] | max, highest] | min | int }}"; }
          {
            condition = "template";
            value_template = "{{ step != 0 and setting != current }}";
          }
          {
            action = "climate.set_temperature";
            target.entity_id = airConditioner;
            data.temperature = "{{ setting }}";
          }
        ];
      }
      {
        # Alexaやリモコンで既に止めていても、Home Assistantからは暖房のままに見える。
        # オフを送り直して状態を揃えないと、帰ってきた後の調節で動き出す。
        id = "ncaq_room_heating_off_away";
        alias = "ncaqが出かけた時、暖房を止める";
        # 家を離れた時をきっかけにすると、
        # 後から条件が揃った時や、待つ間にHome Assistantが再起動した時に止め損ねる。
        triggers = [
          {
            trigger = "time_pattern";
            minutes = "/5";
          }
        ];
        conditions = [
          isHeating
          # 位置の誤差や、ごみ出しのような短い外出では止めない。
          # 家以外のゾーンに居る時は、状態が`not_home`ではなくゾーンの名前になる。
          {
            condition = "template";
            value_template = "{{ has_value('${phone}') and not is_state('${phone}', 'home') and now() - states['${phone}'].last_changed >= timedelta(minutes=10) }}";
          }
          # 位置が間違っていても、部屋に居る間は止めない。
          # 在室が分からない時は、センサーの電池が切れている間ずっと止まらないのを避けるために、止める。
          {
            condition = "not";
            conditions = [ (stateIs roomPresence "on") ];
          }
        ];
        actions = [ (act "climate.turn_off" airConditioner) ];
      }
    ];
  };
}
