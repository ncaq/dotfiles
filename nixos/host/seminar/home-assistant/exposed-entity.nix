/**
  Home Assistantの音声アシスタントに見せるエンティティを決める。

  見せたエンティティは、名前と種類と部屋の一覧として、会話エージェントへの毎回の要求に載る。
  `mcp_server`の統合で外から繋ぐClaudeなども、同じものを見る。

  隠していなくて無効でもないエンティティは、全て見せる。
  隠しているのは代わりのエンティティを宣言した元のエンティティ(`hidden-entity.nix`)で、
  それも見せると、同じ機器がいくつも見えて、操作する相手を取り違える。
  他に見せないものは`unexposedEntities`に書く。

  画面で変えても、次に起動した時にここの規則へ戻る。
  新しくできたエンティティは、次の起動から見せる。
*/
{ lib, config, ... }:
let
  inherit (config.local.homeAssistant)
    hiddenEntities
    unexposedEntities
    updateExistingStorage
    updateStorage
    ;
in
{
  options.local.homeAssistant.unexposedEntities = lib.mkOption {
    type = lib.types.listOf lib.types.str;
    default = [ ];
    description = "隠していないが、Home Assistantの音声アシスタントには見せないエンティティのID。";
  };

  config = {
    # IDは画面で決まるので、画面でIDを変えたら、ここも直す。
    # 合わなくなったIDは、エラーにならずに、見せるようになるだけになる。
    local.homeAssistant.unexposedEntities = [
      # keep-sorted start
      "switch.hankyu_room_air_conditioner" # 同じ機器の`climate`のエンティティと重なる
      "switch.ncaq_room_air_conditioner" # 同じ機器の`climate`のエンティティと重なる
      # keep-sorted end
    ];

    containers.hass.config =
      { lib, pkgs, ... }:
      let
        # 隠す処理と同じ起動の中で動くので、まだ隠されていないものも宣言から外す。
        isExcluded = "IN(${builtins.toJSON (hiddenEntities ++ unexposedEntities)}[])";
        exposeEntities = pkgs.writeText "home-assistant-expose-entities.jq" ''
          .data.entities[]? |= (
            .options.conversation.should_expose = (
              .hidden_by == null and .disabled_by == null and (.entity_id | ${isExcluded} | not)
            )
          )
        '';
        # 固有のIDを持たないエンティティは、エンティティの一覧に載らずに、このファイルに設定を持つ。
        setExposedEntities = pkgs.writeText "home-assistant-set-exposed-entities.jq" ''
          .data.assistants.conversation.expose_new = true
          | .data.exposed_entities |= (
            (. // {})
            | with_entries(.value.assistants.conversation.should_expose = (.key | ${isExcluded} | not))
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
