# `prompt`が組み立てたプロンプトを、
# チャット版のLLMサービスへ渡すためにファイルとして配置するモジュール。
{
  config,
  ...
}:
{
  home.file = {
    # Claude Codeの場所に置く意味はありませんが、
    # 他に置くのに良い場所が無いので、関連する場所として間借りします。
    # 自動で更新する手段の無いサービスには、更新されたら手で設定画面に貼り付けます。
    ".claude/CHAT_ASSISTANT.md".text = config.prompt.chatAssistant;
    ".claude/CHAT_ASSISTANT_MINI.md".source = config.prompt.chatAssistantMini;
  };
}
