/**
  Home Assistantのダッシュボードを宣言して、最初に開く画面にする。

  設定の中での名前はLovelaceになっている。
  ここで宣言したダッシュボードは画面からは編集できない。
  利用者がプロフィールの画面で選んだダッシュボードは、ここの既定より優先される。

  カードには名前を必ず書く。
  書かないと画面で付けた機器の名前が出るが、
  それには部屋の持ち主の名前が入っていて、表示が他のカードと揃わない。
*/
{ lib, config, ... }:
let
  inherit (config.local.homeAssistant) updateExistingStorage updateStorage;

  # ハイフンの入っていない名前は、Home Assistantが受け付けない。
  urlPath = "nixos-lovelace";

  heading = icon: heading: {
    type = "heading";
    inherit icon heading;
  };
  tile = name: entity: {
    type = "tile";
    inherit name entity;
  };
  withFeatures =
    features: card:
    card
    // {
      features = map (type: { inherit type; }) features;
      grid_options.columns = "full";
    };
  # 押すとその場で実行する。
  # 既定では、押すとエンティティの詳細が開く。
  performOnTap =
    perform_action: data: card:
    card
    // {
      tap_action = {
        action = "perform-action";
        inherit perform_action data;
      };
    };
  # 名前で押せることを実際の照明で確かめたボタンだけを使う(`switchbot-remote.nix`)。
  remoteButton =
    icon: name: entity_id:
    performOnTap "switchbot_remote.press_button"
      {
        inherit entity_id;
        button = name;
      }
      {
        type = "button";
        inherit icon name;
        show_state = false;
      };
  # Alexaのアプリで作った定型アクションを実行する。
  # 家中の家電をまとめて動かすものがあり、押し間違えると戻すのが面倒なので、必ず確認を挟む。
  alexaRoutine =
    icon: name: entity_id: confirmation:
    lib.recursiveUpdate (performOnTap "button.press" { inherit entity_id; } {
      type = "button";
      inherit icon name;
      show_state = false;
    }) { tap_action.confirmation.text = confirmation; };
  # Alexaのアラームなどは、何も掛かっていない間は利用不可になる。
  whenAvailable =
    card:
    card
    // {
      visibility = [
        {
          condition = "state";
          inherit (card) entity;
          state_not = "unavailable";
        }
      ];
    };
  airConditioner =
    entity:
    withFeatures [
      "climate-hvac-modes"
      "target-temperature"
    ] (tile "エアコン" entity);
  section = cards: {
    type = "grid";
    inherit cards;
  };
in
{
  containers.hass.config =
    {
      lib,
      pkgs,
      config,
      ...
    }:
    let
      setDefaultPanel = pkgs.writeText "home-assistant-set-default-panel.jq" ''
        .data.core.default_panel = ${builtins.toJSON urlPath}
      '';
      # 既定の画面はサイドバーの一番上に出るが、利用者ごとに保存された並びがあるとそちらが優先される。
      # 並べ替えていなくても、サイドバーの編集で項目を1つ隠しただけで、その時の全ての項目の並びが保存される。
      # 並びに無いものは下に回されるので先頭に足して、残りの順番はそのままにする。
      moveToTop = pkgs.writeText "home-assistant-move-dashboard-to-top.jq" ''
        ${builtins.toJSON urlPath} as $dashboard
        | if (.data.sidebar.panelOrder? | type) == "array" then
            .data.sidebar.panelOrder |= [$dashboard] + (. - [$dashboard])
          else
            .
          end
      '';
    in
    {
      services.home-assistant = {
        config.lovelace = {
          # 追加のカードも画面からは足せないようにして、`customLovelaceModules`だけで管理する。
          resource_mode = "yaml";
          dashboards.${urlPath} = {
            mode = "yaml";
            filename = "ui-lovelace.yaml";
            title = "自宅";
            icon = "mdi:home";
            show_in_sidebar = true;
          };
        };
        lovelaceConfig = {
          title = "自宅";
          views = [
            {
              title = "自宅";
              path = "home";
              type = "sections";
              max_columns = 4;
              sections = [
                (section [
                  (heading "mdi:sofa" "リビング")
                  (tile "温度" "sensor.living_temperature")
                  (tile "湿度" "sensor.living_humidity")
                  (tile "ライト" "light.dining")
                  (remoteButton "mdi:weather-night" "常夜灯" "switch.rihinkurumu_taininkunoraito")
                  (tile "在室" "binary_sensor.dining_presence")
                  (tile "照明の自動管理を止める" "input_boolean.auto_lighting_paused")
                  (tile "換気扇" "switch.ventilation_fan")
                  # 1段に2枚並び、常夜灯のボタンだけは2段分の高さがある。
                  # ここまでで4段がちょうど埋まるので、テレビとレコーダーは同じ段に並ぶ。
                  (tile "テレビ" "switch.rihinkurumu_regza_65x8900l")
                  (tile "レコーダー" "switch.rihinkurumu_teisukuhureya_bdr_bdz_zw1800")
                  (withFeatures [
                    "media-player-playback"
                    "media-player-volume-slider"
                  ] (tile "Echo Dot" "media_player.flock"))
                  (whenAvailable (tile "次のアラーム" "sensor.flock_next_alarm"))
                  (whenAvailable (tile "次のタイマー" "sensor.flock_next_timer"))
                  (whenAvailable (tile "次のリマインダー" "sensor.flock_next_reminder"))
                  (alexaRoutine "mdi:weather-sunset-up" "おはよう" "button.ncaq_ncaq_net_ohayou" "Alexaの「おはよう」を実行しますか?")
                  (alexaRoutine "mdi:exit-run" "出かけます"
                    "button.ncaq_ncaq_net_chu_kakemasu_zhao_ming_terehi_eakon_yin_le_woohu"
                    "照明、テレビ、エアコン、音楽をオフにしますか?"
                  )
                  (withFeatures [ "vacuum-commands" ] (tile "ロボット掃除機" "vacuum.rihinkurumu_roborock_qrevo_c"))
                ])
                (section [
                  (heading "mdi:desktop-tower-monitor" "ncaqの部屋")
                  (tile "温度" "sensor.ncaq_room_temperature")
                  (tile "湿度" "sensor.ncaq_room_humidity")
                  (tile "CO2" "sensor.ncaq_room_co2")
                  (tile "ドア" "binary_sensor.ncaq_room_door")
                  (tile "ライト" "light.ncaq_room")
                  (remoteButton "mdi:monitor-shimmer" "パソコンくっきり" "switch.ncaq_room_light")
                  (tile "在室" "binary_sensor.ncaq_room_presence")
                  (performOnTap "script.wake_bullet" { } (tile "bulletを起動" "script.wake_bullet"))
                  (airConditioner "climate.ncaq_room_air_conditioner")
                  (withFeatures [ "fan-speed" "fan-oscillate" ] (tile "サーキュレーター" "fan.ncaq_room_circulator"))
                ])
                (section [
                  (heading "mdi:bed" "hankyuの部屋")
                  (tile "温度" "sensor.hubmini_matter_c8d3_temperature")
                  (tile "湿度" "sensor.hubmini_matter_c8d3_humidity")
                  (tile "ライト" "light.hankyu_room")
                  (airConditioner "climate.hankyu_room_air_conditioner")
                ])
                (section [
                  (heading "mdi:chart-line" "天気と推移")
                  {
                    type = "weather-forecast";
                    entity = "weather.zi_zhai";
                    name = "天気";
                    forecast_type = "daily";
                  }
                  {
                    type = "history-graph";
                    title = "CO2";
                    hours_to_show = 24;
                    entities = [
                      {
                        entity = "sensor.ncaq_room_co2";
                        name = "ncaqの部屋";
                      }
                    ];
                  }
                  {
                    type = "history-graph";
                    title = "温度";
                    hours_to_show = 24;
                    entities = [
                      {
                        entity = "sensor.living_temperature";
                        name = "リビング";
                      }
                      {
                        entity = "sensor.ncaq_room_temperature";
                        name = "ncaqの部屋";
                      }
                      {
                        entity = "sensor.hubmini_matter_c8d3_temperature";
                        name = "hankyuの部屋";
                      }
                    ];
                  }
                ])
              ];
            }
          ];
        };
      };

      systemd.services.home-assistant.preStart = ''
        ${lib.getExe updateStorage} frontend.system_data --from-file ${setDefaultPanel}
        # サイドバーの並びは利用者ごとのファイルにある。
        for file in ${config.services.home-assistant.configDir}/.storage/frontend.user_data_*; do
          ${lib.getExe updateExistingStorage} "''${file##*/}" --from-file ${moveToTop}
        done
      '';
    };
}
