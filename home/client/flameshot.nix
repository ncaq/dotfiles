{ config, ... }:
{
  # 注釈の書き込みやピン留めができるスクリーンショットツール。
  # `settings`を書くと設定ファイルがストアへのリンクになるので、
  # Flameshotの設定画面で変えた値は保存されません。
  services.flameshot = {
    enable = true;
    settings.General = {
      # FlameshotはX11でもXDG Desktop Portalで撮影しようとしますが、
      # `xdg-desktop-portal-gtk`はScreenshotを実装していないので、
      # X11から直接撮影する経路に固定します。
      # Waylandのセッションでは無視されます。
      useX11LegacyScreenshot = true;
      savePath = "${config.home.homeDirectory}/Pictures";
      # 保存のたびに保存先を尋ねるダイアログを出しません。
      savePathFixed = true;
      # Flameshotが品質を指定できるのはJPEGだけで、
      # WebPなどは非可逆の既定の品質で保存されるので、
      # 可逆で保存できるPNGにします。
      saveAsFileExtension = ".png";
      filenamePattern = "screenshot-%F_%H-%M-%S";
      showStartupLaunchMessage = false;
    };
  };
}
