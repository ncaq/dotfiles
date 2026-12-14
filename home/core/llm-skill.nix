# LLM向けのスキルやそれに近いものの読み込みを行います。
# Claude Code向けにはmarketplace経由ではなくビルド済みプラグインを直接読み込むことで、
# ヘルパスクリプトまでnixで管理できます。
# 詳細はモジュール提供側の定義を参照してください。
{ config, inputs, ... }:
{
  imports = [
    inputs.konoka.homeModules.default
    inputs.blue-prompt.homeModules.default
  ];

  # OpenCodeはストレージの小さい環境では入れないので、入れる環境でだけ連携します。
  konoka = {
    claude-code.enable = true;
    opencode.enable = config.programs.opencode.enable;
  };

  blue-prompt = {
    claude-code.enable = true;
    opencode.enable = config.programs.opencode.enable;
  };

  # このリポジトリ自身が持つ個人的な情報のプラグインです。
  # claude.aiにはGitHubのmarketplaceとして登録していて、
  # ローカルではソースのパスから直接読み込みます。
  # claude.aiから同期された分と重なっても実害はないので、
  # 重複は避けていません。
  # スキルの列挙は連結したプロンプトと揃えるために`prompt`が行います。
  programs.claude-code.plugins.ncaq-profile = config.prompt.profilePlugin;
  programs.opencode.skills = config.prompt.profileSkills;
}
