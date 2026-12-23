# LLM向けのスキルやそれに近いものの読み込みを行います。
# Claude Code向けにはmarketplace経由ではなくビルド済みプラグインを直接読み込むことで、
# ヘルパスクリプトまでnixで管理できます。
{ config, inputs, ... }:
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

  # このリポジトリ自身が持つ個人的な情報のプラグインです。
  # claude.aiから同期された分と重なっても実害はないので、
  # 重複は避けていません。
  programs.claude-code.plugins.ncaq-profile = config.prompt.profilePlugin;
  programs.opencode.skills = config.prompt.profileSkills;
}
