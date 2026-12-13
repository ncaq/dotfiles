# LLM向けのスキルやそれに近いものの読み込みを行います。
# Claude Code向けにはmarketplace経由ではなくビルド済みプラグインを直接読み込むことで、
# ヘルパスクリプトまでnixで管理できます。
# 詳細はモジュール提供側の定義を参照してください。
{ lib, inputs, ... }:
let
  # このリポジトリ自身が持つ個人的な情報のプラグインです。
  # claude.aiにはGitHubのmarketplaceとして登録していて、
  # ローカルではソースのパスから直接読み込みます。
  # claude.aiから同期された分と重なっても実害はないので、
  # 重複は避けていません。
  ncaqProfile = ../../plugins/ncaq-profile;
  ncaqProfileSkills = lib.mapAttrs (name: _type: ncaqProfile + "/skills/${name}") (
    lib.filterAttrs (_name: type: type == "directory") (builtins.readDir (ncaqProfile + "/skills"))
  );
in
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

  programs.claude-code.plugins.ncaq-profile = ncaqProfile;
  programs.opencode.skills = ncaqProfileSkills;
}
