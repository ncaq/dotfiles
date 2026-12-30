/**
  Home AssistantからOllamaへ繋げるようにして、使うモデルを宣言する。

  統合と、その中の会話エージェントとAI Taskは、画面から追加する。
  モデルなどは画面で何を選んでも、次に起動した時にここの値へ戻る。
  指示の文章や考えさせるかどうかは宣言していないので、画面で決める。
*/
{ lib, config, ... }:
let
  inherit (config.local.homeAssistant) updateExistingStorage;
  inherit (config.local.ollama) models;
  # 接続先はbulletとseminarのどちらにもなるので、両方にあるモデルを使う。
  sharedModels = lib.intersectLists models.vram32GiB.general models.cpu.general;
  declared = {
    model = lib.head sharedModels;
    # 統合は長さを必ず送るので、項目を消すと統合の既定の8192になる。
    # `null`を送るとOllamaは無視して、繋がった先のホストがモデルに焼き込んだ長さを使う。
    # 焼き込んだものと違う長さを送ると、他のクライアントと交互に使うたびにモデルが読み込み直される。
    num_ctx = null;
    # モデルをメモリに残す秒数。
    # 既定の-1だと、一度話しかけただけでbulletのVRAMが空かなくなる。
    keep_alive = 300;
  };
in
{
  assertions = [
    {
      assertion = sharedModels != [ ];
      message = "Home Assistantが使う、bulletとseminarの両方にある汎用のモデルがありません。";
    }
  ];

  local.ollamaFailover.clients = [ "hass" ];

  containers.hass.config =
    { lib, pkgs, ... }:
    let
      setOllama = pkgs.writeText "home-assistant-set-ollama.jq" ''
        (.data.entries[]? | select(.domain == "ollama")) |= (
          .data.url = ${builtins.toJSON config.local.ollamaFailover.url}
          | (.subentries[]? | select(.subentry_type | IN("conversation", "ai_task_data")) | .data)
              += ${builtins.toJSON declared}
        )
      '';
    in
    {
      systemd.services.home-assistant.preStart = ''
        ${lib.getExe updateExistingStorage} core.config_entries --from-file ${setOllama}
      '';
    };
}
