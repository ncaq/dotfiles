/**
  宣言したダッシュボードを登録して、最初に開く画面にする。

  設定の中での名前はLovelaceになっている。
  ここで宣言したダッシュボードは画面からは編集できない。
  利用者がプロフィールの画面で選んだダッシュボードは、ここの既定より優先される。
*/
{ config, ... }:
let
  inherit (config.local.homeAssistant) updateExistingStorage updateStorage;

  # ハイフンの入っていない名前は、Home Assistantが受け付けない。
  urlPath = "nixos-lovelace";
in
{
  containers.hass.config =
    {
      lib,
      pkgs,
      config,
      ...
    }:
    let
      setDefaultPanel = pkgs.writeText "home-assistant-set-default-panel.jq" ''
        .data.core.default_panel = ${builtins.toJSON urlPath}
      '';
      # 既定の画面はサイドバーの一番上に出るが、利用者ごとに保存された並びがあるとそちらが優先される。
      # 並べ替えていなくても、サイドバーの編集で項目を1つ隠しただけで、その時の全ての項目の並びが保存される。
      # 並びに無いものは下に回されるので先頭に足して、残りの順番はそのままにする。
      moveToTop = pkgs.writeText "home-assistant-move-dashboard-to-top.jq" ''
        ${builtins.toJSON urlPath} as $dashboard
        | if (.data.sidebar.panelOrder? | type) == "array" then
            .data.sidebar.panelOrder |= [$dashboard] + (. - [$dashboard])
          else
            .
          end
      '';
    in
    {
      services.home-assistant.config.lovelace = {
        # 追加のカードも画面からは足せないようにして、`customLovelaceModules`だけで管理する。
        resource_mode = "yaml";
        dashboards.${urlPath} = {
          mode = "yaml";
          filename = "ui-lovelace.yaml";
          title = "自宅";
          icon = "mdi:home";
          show_in_sidebar = true;
        };
      };

      systemd.services.home-assistant.preStart = ''
        ${lib.getExe updateStorage} frontend.system_data --from-file ${setDefaultPanel}
        # サイドバーの並びは利用者ごとのファイルにある。
        for file in ${config.services.home-assistant.configDir}/.storage/frontend.user_data_*; do
          ${lib.getExe updateExistingStorage} "''${file##*/}" --from-file ${moveToTop}
        done
      '';
    };
}
