{ pkgs, ... }:
{
  programs = {
    gh.enable = true;
    git.settings.github.user = "ncaq";
  };
  home.packages = with pkgs; [
    # GitHub Actionsのワークフローを検査します。
    actionlint
    zizmor
  ];
}
