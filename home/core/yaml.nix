{ pkgs, ... }:
let
  yamlFormat = pkgs.formats.yaml { };

  yamllintConfig = {
    extends = "default";
    rules = {
      # デフォルトの行の長さの制限は厳しすぎるので緩和
      line-length = {
        max = 200;
        level = "warning";
      };
      document-start = "disable";
      # GitHub Actionsの`on:`のように、真偽値として読める語をキーに使うことが多いので許可する
      truthy = "disable";
      # prettierと競合しない設定にする
      comments = {
        min-spaces-from-content = 1;
      };
    };
  };
in
{
  home.packages = with pkgs; [
    yamllint
  ];

  xdg.configFile."yamllint/config".source = yamlFormat.generate "yamllint-config" yamllintConfig;
}
