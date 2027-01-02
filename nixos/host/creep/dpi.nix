{ username, ... }:
{
  home-manager.users.${username} = {
    # 内蔵ディスプレイは16インチの1920x1200で物理的には約142DPIですが、
    # このホストでは等倍の96DPIで表示します。
    # `Xft.dpi`が無いと、xmobarはHiDPIの144とみなし、
    # Alacrittyが使うwinitはRandRが報告するパネルの物理サイズから1.5倍を計算するので、明示します。
    xresources.properties."Xft.dpi" = 96;
    # 96DPIではxmobarの高さが20pxなので、トレイもそれに揃えます。
    services.stalonetray.config.icon_size = 20;
  };
}
