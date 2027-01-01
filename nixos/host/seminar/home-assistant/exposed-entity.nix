/**
  Home Assistantの音声アシスタントに見せるエンティティを宣言する。

  会話エージェントが状態を読んで操作できるのは、見せているエンティティだけ。
  `mcp_server`の統合で外から繋ぐClaudeなども、同じものを見る。

  `exposedEntities`に書いたものだけを見せて、他は見せない。
  代わりのエンティティを宣言した元のエンティティも見せると、同じ機器がいくつも見えて、操作する相手を取り違える。
  画面で変えても、次に起動した時にここの値へ戻る。
  新しくできたエンティティも、書くまでは見せない。

  状態を作り直した時は、エンティティができた後の、次の起動から効く。
*/
{ lib, config, ... }:
let
  inherit (config.local.homeAssistant) exposedEntities updateExistingStorage updateStorage;
in
{
  options.local.homeAssistant.exposedEntities = lib.mkOption {
    type = lib.types.listOf lib.types.str;
    default = [ ];
    description = "Home Assistantの音声アシスタントに見せるエンティティのID。";
  };

  config = {
    # 画面から追加した統合のエンティティ。
    # リポジトリで宣言したエンティティは、宣言したモジュールが書く。
    #
    # IDは画面で決まるので、画面でIDを変えたら、ここも直す。
    # 合わなくなったIDは、エラーにならずに、見せなくなるだけになる。
    local.homeAssistant.exposedEntities = [
      # keep-sorted start
      "climate.hankyu_room_air_conditioner" # hankyuの部屋のエアコン
      "climate.ncaq_room_air_conditioner" # ncaqの部屋のエアコン
      "media_player.flock" # リビングのEcho Dot
      "sensor.hubmini_matter_c8d3_humidity" # hankyuの部屋の湿度
      "sensor.hubmini_matter_c8d3_temperature" # hankyuの部屋の温度
      "sensor.lacquer_android_galaxy_tab_s12_ultra_basal_body_temperature" # タブレットが記録した基礎体温
      "sensor.lacquer_android_galaxy_tab_s12_ultra_body_temperature" # タブレットが記録した体温
      "sensor.paint_android_galaxy_z_fold7_basal_body_temperature" # スマートフォンが記録した基礎体温
      "sensor.paint_android_galaxy_z_fold7_body_temperature" # スマートフォンが記録した体温
      "switch.flock_do_not_disturb" # Echo Dotのおやすみモード
      "switch.hankyu_room_circulator" # hankyuの部屋のサーキュレーター
      "switch.ncaq_circulator_horizontal_oscillation" # ncaqの部屋のサーキュレーターの左右の首振り
      "switch.ncaq_circulator_vertical_oscillation" # ncaqの部屋のサーキュレーターの上下の首振り
      "switch.rihinkurumu_regza_65x8900l" # リビングのテレビ
      "switch.rihinkurumu_roborock_qrevo_c_dock_dust_emptying" # ロボット掃除機のドックの、ほこりの排出
      "switch.rihinkurumu_roborock_qrevo_c_dock_mop_drying" # ロボット掃除機のドックの、モップの乾燥
      "switch.rihinkurumu_roborock_qrevo_c_dock_mop_washing" # ロボット掃除機のドックの、モップの洗浄
      "switch.rihinkurumu_teisukuhureya_bdr_bdz_zw1800" # リビングのレコーダー
      "vacuum.rihinkurumu_roborock_qrevo_c" # ロボット掃除機
      # keep-sorted end
    ];

    containers.hass.config =
      { lib, pkgs, ... }:
      let
        isExposed = "IN(${builtins.toJSON exposedEntities}[])";
        exposeEntities = pkgs.writeText "home-assistant-expose-entities.jq" ''
          .data.entities[]? |= (.options.conversation.should_expose = (.entity_id | ${isExposed}))
        '';
        # 固有のIDを持たないエンティティは、エンティティの一覧に載らずに、このファイルに設定を持つ。
        setExposedEntities = pkgs.writeText "home-assistant-set-exposed-entities.jq" ''
          .data.assistants.conversation.expose_new = false
          | .data.exposed_entities |= (
            (. // {})
            | with_entries(.value.assistants.conversation.should_expose = (.key | ${isExposed}))
          )
        '';
      in
      {
        systemd.services.home-assistant.preStart = ''
          ${lib.getExe updateExistingStorage} core.entity_registry --from-file ${exposeEntities}
          ${lib.getExe updateStorage} homeassistant.exposed_entities --from-file ${setExposedEntities}
        '';
      };
  };
}
