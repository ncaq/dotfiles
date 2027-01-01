/**
  Irodori-TTSが使えない時の予備として、Google翻訳の日本語の読み上げを宣言する。

  音声アシスタントが自動で切り替えることは無いので、使う時は画面で選ぶ。

  Google翻訳の項目はこれだけにして、画面で足した他の言語のものは次に起動した時に消す。
  消した項目のエンティティは、Home Assistantが起動した後に自分で片付ける。
*/
{ config, ... }:
let
  inherit (config.local.homeAssistant) updateStorage;
  # 状態のファイルは、項目が1つでも欠けると読み込めずに、全ての統合が使えなくなる。
  entry = {
    # エンティティもこのIDに紐付くので、変えると別のエンティティとして作り直される。
    entry_id = "01MAVYB0PJQEYXAZE6VBMAE9W7";
    domain = "google_translate";
    title = "Google Translate text-to-speech";
    data = {
      language = "ja";
      # 接続するGoogle翻訳のドメインの末尾。
      tld = "com";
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
  containers.hass.config =
    { lib, pkgs, ... }:
    let
      setEntry = pkgs.writeText "home-assistant-set-google-translate.jq" ''
        .data.entries = (
          [.data.entries[]? | select(.domain != "google_translate")]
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
