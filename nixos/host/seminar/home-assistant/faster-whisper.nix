/**
  Home Assistantの音声アシスタントの音声認識に、faster-whisperを使わせる。

  接続先は同じホストのコンテナで決まっていて、秘密情報も要らないので、
  Wyoming Protocolの統合を画面から追加せずに、項目ごと宣言する。
  画面で変えたり消したりしても、次に起動した時にここの値へ戻る。
  Wyoming Protocolの他の接続先は、画面から追加できて、消さない。
*/
{ config, ... }:
let
  inherit (config.local.homeAssistant) updateStorage;
  inherit (config.local.fasterWhisper) hostName port;
  # Home Assistantが統合の項目を区別するID。
  # エンティティもこのIDに紐付くので、変えると別のエンティティとして作り直される。
  entryId = "01MB38W2V6F80GA0RZ2WG5R0BG";
  # 状態のファイルは、項目が1つでも欠けると読み込めずに、全ての統合が使えなくなる。
  entry = {
    entry_id = entryId;
    domain = "wyoming";
    title = "faster-whisper";
    data = {
      host = hostName;
      inherit port;
    };
    version = 1;
    minor_version = 1;
    source = "user";
    unique_id = null;
    options = { };
    subentries = [ ];
    discovery_keys = { };
    disabled_by = null;
    pref_disable_new_entities = false;
    pref_disable_polling = false;
    created_at = "1970-01-01T00:00:00+00:00";
    modified_at = "1970-01-01T00:00:00+00:00";
  };
in
{
  local = {
    fasterWhisper.clients = [ "hass" ];

    homeAssistant.assistPipeline = {
      # サーバが名乗る名前から、統合が付けるID。
      stt_engine = "stt.faster_whisper";
      stt_language = "ja";
    };
  };

  containers.hass.config =
    { lib, pkgs, ... }:
    let
      setEntry = pkgs.writeText "home-assistant-set-wyoming.jq" ''
        .data.entries = (
          [.data.entries[]? | select(.entry_id != ${builtins.toJSON entryId})]
          + [${builtins.toJSON entry}]
        )
      '';
    in
    {
      systemd.services.home-assistant.preStart = ''
        ${lib.getExe updateStorage} core.config_entries --from-file ${setEntry}
      '';
    };
}
