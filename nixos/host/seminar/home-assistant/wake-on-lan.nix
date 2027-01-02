/**
  Home Assistantからbulletを起動するスクリプト。

  画面から追加する`wake_on_lan`の統合のボタンと同じパケットを送る。
  こちらで宣言すると、MACアドレスを`flake.nix`の`hostInfo`だけに書いておける。
*/
{ hostInfo, ... }:
{
  containers.hass.config.services.home-assistant.config = {
    # 画面から統合を追加していなくても、パケットを送るアクションを使えるようにする。
    wake_on_lan = { };
    script.wake_bullet = {
      alias = "bulletを起動";
      # ダッシュボードでは部屋の見出しがPCの形なので、機器ではなく起動する動作の形にする。
      icon = "mdi:rocket-launch";
      sequence = [
        {
          action = "wake_on_lan.send_magic_packet";
          data.mac = hostInfo.bullet.macAddress;
        }
      ];
    };
  };
}
