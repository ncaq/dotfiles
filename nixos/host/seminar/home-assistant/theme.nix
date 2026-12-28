/**
  Home Assistantの画面の配色を宣言する。

  既定のテーマは画面のアクションで変えても、次に起動した時にここの値へ戻る。
  利用者がプロフィールの画面で選んだテーマは、既定のテーマより優先される。
*/
{ config, ... }:
let
  inherit (config.local.homeAssistant) updateStorage;
  themeName = "home";
  colors = {
    # 電池の残量が30%以上70%未満の時の色。
    # ニッケル水素の充電池は電圧が低いので、充電したばかりでもこの範囲になる。
    # 上流の既定のオレンジでは、本当に交換が必要な電池の赤が目立たない。
    # 範囲の境目は上流のフロントエンドに直に書かれていて、設定では変えられない。
    state-sensor-battery-medium-color = "var(--blue-color)";
  };
in
{
  containers.hass.config =
    { lib, pkgs, ... }:
    let
      # 暗い時のテーマを空にすると、明るい時と同じテーマが使われる。
      setDefaultTheme = pkgs.writeText "home-assistant-set-default-theme.jq" ''
        .data += ${
          builtins.toJSON {
            frontend_default_theme = themeName;
            frontend_default_dark_theme = null;
          }
        }
      '';
    in
    {
      services.home-assistant.config.frontend.themes.${themeName} = {
        # 片方しか無いと、端末の明暗の設定に関わらず、画面がその片方に固定される。
        modes = {
          light = colors;
          dark = colors;
        };
      };

      systemd.services.home-assistant.preStart = ''
        ${lib.getExe updateStorage} frontend_theme --from-file ${setDefaultTheme}
      '';
    };
}
