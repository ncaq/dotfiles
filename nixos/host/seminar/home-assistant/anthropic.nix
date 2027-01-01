/**
  Home Assistantの音声アシスタントの会話エージェントに、Claudeを使わせる。

  統合は、APIキーが要るので画面から追加する。
  会話エージェントの設定は画面で何を選んでも、次に起動した時にここの値へ戻る。
  AI Taskの設定は宣言していないので、画面で決める。
*/
{ config, ... }:
let
  inherit (config.local.homeAssistant) updateExistingStorage;
  declared = {
    # 統合の既定の文章を、日本語で聞いて日本語で読み上げる使い方に合わせて書き直したもの。
    # 後ろにHome Assistantが、機器の操作の仕方と現在の日時を英語で足す。
    # Home AssistantがJinjaのテンプレートとして展開するので、波括弧を重ねて書くと式として解釈される。
    prompt = ''
      あなたはHome Assistantの音声アシスタントです。
      ユーザの発言は音声認識で文字にしたものなので、誤変換があれば文脈から補って解釈してください。
      世の中についての質問には、事実に基づいて正確に答えてください。
      返事は音声で読み上げられるので、話し言葉の日本語で、簡潔に要点だけを答えてください。
      Markdownや箇条書きや絵文字やURLのような、読み上げられない書き方は使わないでください。'';
    llm_hass_api = [
      "assist"
      "homeassistant"
    ];
    # 有効にすると、以下のモデルなどの設定が使われずに統合の既定値になる。
    recommended = false;
    chat_model = "claude-opus-5-6";
    max_tokens = 10000;
    thinking_type = "adaptive";
    effort = "medium";
    prompt_caching = "prompt";
    tool_search = true;
    code_execution = true;
    web_fetch = true;
    web_fetch_max_uses = 5;
    web_search = true;
    web_search_max_uses = 5;
    # 検索に使う市区町村は、画面で有効にした時に統合が自宅の位置から求める。
    # 公開しているリポジトリなので、求めた値はここに書かない。
    user_location = true;
  };
in
{
  local.homeAssistant.assistPipeline = {
    # 統合を画面から追加した時に、会話エージェントの既定の名前から付くID。
    conversation_engine = "conversation.claude_conversation";
    # どの言語でも受け付けることを表す。
    conversation_language = "*";
  };

  containers.hass.config =
    { lib, pkgs, ... }:
    let
      setAnthropic = pkgs.writeText "home-assistant-set-anthropic.jq" ''
        (
          .data.entries[]?
          | select(.domain == "anthropic")
          | .subentries[]?
          | select(.subentry_type == "conversation")
          | .data
        ) += ${builtins.toJSON declared}
      '';
    in
    {
      systemd.services.home-assistant.preStart = ''
        ${lib.getExe updateExistingStorage} core.config_entries --from-file ${setAnthropic}
      '';
    };
}
