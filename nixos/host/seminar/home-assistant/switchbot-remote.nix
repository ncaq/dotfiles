/**
  SwitchBotに登録した赤外線のリモコンのボタンを、名前を指定して押すアクションを足す。

  上流の`switchbot_cloud`の統合は、照明のリモコンにはオンとオフしか送れない。
  「常夜灯」のようなボタンは、同じクラウドのAPIに名前を渡すと押せる。

  APIのトークンは、`switchbot_cloud`の統合が画面で受け取って持っているものを借りる。
  こちらで別に持つと、同じ秘密情報を2箇所で管理することになる。
*/
{ pkgs-unstable, ... }:
{
  containers.hass.config.services.home-assistant = {
    # Home Assistant本体と同じチャンネルから取る(`package.nix`)。
    customComponents = [
      (pkgs-unstable.buildHomeAssistantComponent {
        owner = "ncaq";
        domain = "switchbot_remote";
        version = "1.0.0";
        src = ./switchbot_remote;
      })
    ];
    config.switchbot_remote = { };
  };
}
