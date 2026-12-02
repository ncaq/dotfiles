# LLM向けのスキルやそれに近いものの読み込みを行います。
# Claude Code向けにはmarketplace経由ではなくビルド済みプラグインを直接読み込むことで、
# ヘルパスクリプトまでnixで管理できます。
# 詳細はモジュール提供側の定義を参照してください。
{ inputs, config, ... }:
{
  imports = [
    inputs.konoka.homeModules.default
    inputs.blue-prompt.homeModules.default
  ];

  konoka = {
    claude-code.enable = true;
    opencode.enable = true;
  };

  blue-prompt = {
    claude-code.enable = true;
    opencode.enable = true;
  };

  # `prompt`のうち関係する作業の時だけ読ませるものを、
  # このリポジトリのスキルとして配置します。
  # `~/.claude/skills/<name>/SKILL.md`と`~/.config/opencode/skills/<name>/SKILL.md`になります。
  # OpenCodeは`~/.claude/skills/`も読みますが、
  # その互換機能に頼らずにそれぞれへ明示的に渡します。
  # 同じ名前のスキルはOpenCodeの設定ディレクトリの方が優先されるので、
  # 両方から見えても問題ありません。
  programs = {
    claude-code.skills = config.prompt.codingAgentSkills;
    opencode.skills = config.prompt.codingAgentSkills;
  };
}
