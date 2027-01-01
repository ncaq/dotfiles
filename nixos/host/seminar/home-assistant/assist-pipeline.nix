/**
  Home Assistantの音声アシスタントを宣言する。

  音声認識と会話エージェントと読み上げは、それぞれを用意するモジュールが`assistPipeline`に書く。
  画面で変えても、次に起動した時にここの値へ戻る。
  他の音声アシスタントは、画面から追加できて、消さない。
*/
{ lib, config, ... }:
let
  inherit (config.local.homeAssistant) assistPipeline updateStorage;
  # Home Assistantが音声アシスタントを区別するID。
  # スマートフォンなどの端末はこのIDで使うものを選んでいるので、変えると選び直しになる。
  id = "01mavz6h2jqjt2y94hgjmr1wt5";
in
{
  options.local.homeAssistant.assistPipeline = lib.mkOption {
    type =
      with lib.types;
      attrsOf (
        nullOr (oneOf [
          bool
          str
        ])
      );
    description = ''
      音声アシスタントの設定。
      名前と値は、`.storage/assist_pipeline.pipelines`の項目と同じ。
    '';
  };

  config = {
    local.homeAssistant.assistPipeline = {
      inherit id;
      # 音声認識も会話エージェントも読み上げも入れ替わるので、どの部品の名前も付けない。
      name = "maid-gear";
      language = "ja";
      # 家電の操作のような決まった言い方は、会話エージェントに渡さずにHome Assistantが自分で処理する。
      # 返事が速くて、APIの料金もかからない。
      prefer_local_intents = true;
      # 呼びかけの言葉で起動する端末は無い。
      wake_word_entity = null;
      wake_word_id = null;
    };

    containers.hass.config =
      { lib, pkgs, ... }:
      let
        setPipeline = pkgs.writeText "home-assistant-set-assist-pipeline.jq" ''
          .data.items = (
            [.data.items[]? | select(.id != ${builtins.toJSON id})]
            + [${builtins.toJSON assistPipeline}]
          )
          | .data.preferred_item = ${builtins.toJSON id}
        '';
      in
      {
        systemd.services.home-assistant.preStart = ''
          ${lib.getExe updateStorage} assist_pipeline.pipelines --from-file ${setPipeline}
        '';
      };
  };
}
