/**
  Home Assistantの音声アシスタントの音声認識に、faster-whisperを使わせる。

  接続先は同じホストのコンテナで決まっていて、秘密情報も要らないので、
  Wyoming Protocolの統合を画面から追加せずに、項目ごと宣言する。
  画面で変えたり消したりしても、次に起動した時にここの値へ戻る。
  Wyoming Protocolの他の接続先は、画面から追加できて、消さない。

  音声アシスタントは、全てのもので音声認識を宣言する。
  読み上げは`irodori.nix`が宣言する。
  会話エージェントは、画面で追加した統合のものなので、画面で決める。
  状態を作り直した時は、音声アシスタントは最初の起動の途中で作られるので、次の起動から効く。
*/
{ config, ... }:
let
  inherit (config.local.homeAssistant) updateExistingStorage updateStorage;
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
  speechToText = {
    # サーバが名乗る名前から、統合が付けるID。
    stt_engine = "stt.faster_whisper";
    stt_language = "ja";
  };
in
{
  local.fasterWhisper.clients = [ "hass" ];

  containers.hass.config =
    { lib, pkgs, ... }:
    let
      setEntry = pkgs.writeText "home-assistant-set-wyoming.jq" ''
        .data.entries = (
          [.data.entries[]? | select(.entry_id != ${builtins.toJSON entryId})]
          + [${builtins.toJSON entry}]
        )
      '';
      setSpeechToText = pkgs.writeText "home-assistant-set-speech-to-text.jq" ''
        .data.items[]? += ${builtins.toJSON speechToText}
      '';
    in
    {
      systemd.services.home-assistant.preStart = ''
        ${lib.getExe updateStorage} core.config_entries --from-file ${setEntry}
        ${lib.getExe updateExistingStorage} assist_pipeline.pipelines --from-file ${setSpeechToText}
      '';
    };
}
