{
  pkgs,
  lib,
  inputs,
  ...
}:
lib.mkIf pkgs.stdenv.hostPlatform.isx86_64 {
  xsession = {
    enable = true;
    windowManager.command = "xmonad-launch";
  };

  # XMonadは親ウィンドウを付け替えないウィンドウマネージャですが、
  # JavaのAWTはそれを自動で判別できず、ウィンドウの中身を正しく描画できないことがあります。
  home.sessionVariables._JAVA_AWT_WM_NONREPARENTING = "1";
  # systemdのユーザサービスとして起動するアプリにも渡します。
  xsession.importedVariables = [ "_JAVA_AWT_WM_NONREPARENTING" ];

  home.packages = [
    inputs.dot-xmonad.packages.${pkgs.stdenv.hostPlatform.system}.default
  ];
}
