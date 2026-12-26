{
  pkgs,
  lib,
  ...
}:
lib.mkIf pkgs.stdenv.hostPlatform.isx86_64 {
  services = {
    # SNI(StatusNotifierItem)をXEmbedに変換してstalonetrayで表示できるようにします。
    # trayscaleなどのSNIアプリケーション向けです。
    snixembed.enable = true;

    # xmobarの右端に重ねて表示するシステムトレイ。
    # トレイの幅に応じてxmobarの右端を空けるのはXMonadの設定が行います。
    stalonetray = {
      enable = true;
      config = {
        # xmobarと同じモニタ0の右上に置き、アイコンが増えたら左へ伸ばします。
        monitor = 0;
        geometry = "1x1-0+0";
        grow_gravity = "NE";
        icon_gravity = "NE";
        # xmobarの高さに揃えます。
        # xmobarの高さは`.xmonad`の`ByDpi`が`Xft.dpi`から決めています。
        # `Xft.dpi`が無ければHiDPIとみなして26pxになるので、既定値もそれに合わせます。
        icon_size = lib.mkDefault 26;
        kludges = "force_icons_size";
        # 自動判定で右端が予約されないように上端を明示します。
        window_strut = "top";
        background = "#000000";
      };
    };
  };
}
