/**
  Home Assistantの音声アシスタントの読み上げに、Irodori-TTSを使わせる。

  上流のOpenAIの統合は接続先を変えられないので、
  OpenAI互換のサーバに繋げるカスタム統合の`openai_tts`を使う。

  `faster-whisper.nix`と同じ理由で、統合を画面から追加せずに項目ごと宣言する。
  画面で変えたり消したりしても、次に起動した時にここの値へ戻る。
  `openai_tts`の他の接続先は、画面から追加できて、消さない。
*/
{ config, pkgs-unstable, ... }:
let
  inherit (config.local.homeAssistant) updateExistingStorage updateStorage;
  inherit (config.local.irodori) defaultVoice modelName url;
  # Home Assistantが統合の項目とその中のプロファイルを区別するID。
  # エンティティもこのIDに紐付くので、変えると別のエンティティとして作り直される。
  entryId = "01MBBP09WHFCXNJ3YEBGHFM7CF";
  profileId = "01MB0NW8AQ4MJ2EYVMAZ0Q0FAK";
  profileName = "Irodori";
  # 状態のファイルは、項目が1つでも欠けると読み込めずに、全ての統合が使えなくなる。
  entry = {
    entry_id = entryId;
    domain = "openai_tts";
    title = "Irodori-TTS";
    data = {
      url = "${url}/audio/speech";
      # 特定のサービスに合わせた制限を掛けずに、どの項目もサーバへそのまま渡す。
      provider = "custom";
      unique_id = entryId;
    };
    version = 2;
    minor_version = 1;
    source = "user";
    unique_id = entryId;
    options = { };
    subentries = [
      {
        subentry_id = profileId;
        subentry_type = "profile";
        title = profileName;
        unique_id = null;
        data = {
          profile_name = profileName;
          unique_id = profileId;
          model = modelName;
          voice = defaultVoice;
          speed = 1.0;
          audio_format = "mp3";
          chime = false;
          # 声のファイルを作る時に音量は揃えてある。
          # 有効にすると、ffmpegを通す分だけ鳴り始めが遅れる。
          normalize_audio = false;
          # 会話エージェントが返事を書き終わるのを待たずに、書けた文から読み上げる。
          stream_pipelining = true;
        };
      }
    ];
    discovery_keys = { };
    disabled_by = null;
    pref_disable_new_entities = false;
    pref_disable_polling = false;
    created_at = "1970-01-01T00:00:00+00:00";
    modified_at = "1970-01-01T00:00:00+00:00";
  };
  textToSpeech = {
    # プロファイルの名前から、統合が付けるID。
    tts_engine = "tts.openai_tts_irodori";
    tts_language = "ja";
    # `null`だと、プロファイルに書いた声を使う。
    tts_voice = null;
  };
in
{
  local.irodori.clients = [ "hass" ];

  containers.hass.config =
    { lib, pkgs, ... }:
    let
      setEntry = pkgs.writeText "home-assistant-set-openai-tts.jq" ''
        .data.entries = (
          [.data.entries[]? | select(.entry_id != ${builtins.toJSON entryId})]
          + [${builtins.toJSON entry}]
        )
      '';
      setTextToSpeech = pkgs.writeText "home-assistant-set-text-to-speech.jq" ''
        .data.items[]? += ${builtins.toJSON textToSpeech}
      '';
    in
    {
      services.home-assistant.customComponents = [
        # Home Assistant本体と同じチャンネルから取る(`package.nix`)。
        pkgs-unstable.home-assistant-custom-components.openai-tts
      ];
      systemd.services.home-assistant.preStart = ''
        ${lib.getExe updateStorage} core.config_entries --from-file ${setEntry}
        ${lib.getExe updateExistingStorage} assist_pipeline.pipelines --from-file ${setTextToSpeech}
      '';
    };
}
