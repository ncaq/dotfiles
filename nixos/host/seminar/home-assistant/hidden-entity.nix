/**
  代わりのエンティティを宣言した元のエンティティを、Home Assistantが起動する前に隠す。

  同じ機器が2つ並ばないようにするため。
  隠すと画面の一覧に出なくなるだけで、代わりのエンティティや自動化からはそのまま使える。
  画面で表示に戻しても、次に起動した時にまた隠れる。
*/
{ lib, config, ... }:
let
  inherit (config.local.homeAssistant) hiddenEntities updateExistingStorage;
in
{
  options.local.homeAssistant.hiddenEntities = lib.mkOption {
    type = lib.types.listOf lib.types.str;
    default = [ ];
    description = "Home Assistantの画面の一覧から隠すエンティティのID。";
  };

  config.containers.hass.config =
    { lib, pkgs, ... }:
    let
      # 統合が自分で隠したものは、その記録を残すために触らない。
      hideEntities = pkgs.writeText "home-assistant-hide-entities.jq" ''
        (
          .data.entities[]?
          | select(.hidden_by == null and (.entity_id | IN(${builtins.toJSON hiddenEntities}[])))
          | .hidden_by
        ) = "user"
      '';
    in
    {
      systemd.services.home-assistant.preStart = ''
        ${lib.getExe updateExistingStorage} core.entity_registry --from-file ${hideEntities}
      '';
    };
}
