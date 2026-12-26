{ username, ... }:
{
  # 96DPIのこのホストではxmobarの高さが20pxなので、トレイもそれに揃えます。
  home-manager.users.${username}.services.stalonetray.config.icon_size = 20;
}
