/**
  赤外線のリモコンの照明を、ライトのエンティティとして見せる。

  上流の`switchbot_cloud`の統合は、赤外線の照明をスイッチとして作る。
  そのままでは、画面のライトの一覧にも、音声や会話エージェントのライトの操作にも出てこない。

  赤外線は送るだけで、照明の本当の状態は分からない。
  状態は、オンかオフか名前で押すボタン(`switchbot-remote.nix`)のうち、最後にHome Assistantから送ったもので決まる。
  起動してから一度も送っていない間は不明になる。
  壁のスイッチや手元のリモコンで変えたことは伝わらない。
*/
{ lib, ... }:
let
  lights = {
    dining = {
      name = "ダイニング ライト";
      source = "switch.rihinkurumu_taininkunoraito";
    };
    ncaq_room = {
      name = "ncaqの部屋 ライト";
      source = "switch.ncaq_room_light";
    };
    hankyu_room = {
      name = "hankyuの部屋 ライト";
      source = "switch.hankyu_room_light";
    };
  };

  mkLight =
    id:
    { name, source }:
    let
      call = action: [
        {
          inherit action;
          target.entity_id = source;
        }
      ];
    in
    {
      inherit name;
      unique_id = "infrared_light_${id}";
      default_entity_id = "light.${id}";
      # `unknown`のような真偽値でない文字をそのまま渡すと、Home Assistantがエラーをログに書く。
      state = "{{ states('${source}') if states('${source}') in ['on', 'off'] else none }}";
      availability = "{{ states('${source}') != 'unavailable' }}";
      turn_on = call "switch.turn_on";
      turn_off = call "switch.turn_off";
    };
in
{
  local.homeAssistant = {
    hiddenEntities = lib.mapAttrsToList (_: light: light.source) lights;
    exposedEntities = map (id: "light.${id}") (lib.attrNames lights);
  };

  containers.hass.config.services.home-assistant.config.template = [
    { light = lib.mapAttrsToList mkLight lights; }
  ];
}
