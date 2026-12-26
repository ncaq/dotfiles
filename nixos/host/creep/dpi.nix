{ username, ... }:
{
  home-manager.users.${username} = {
    # xmobarは`Xft.dpi`が無いとHiDPIとみなすので、
    # 内蔵ディスプレイが96DPIのこのホストでは明示します。
    xresources.properties."Xft.dpi" = 96;
    # 96DPIではxmobarの高さが20pxなので、トレイもそれに揃えます。
    services.stalonetray.config.icon_size = 20;
  };
}
