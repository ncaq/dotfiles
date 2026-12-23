{
  pkgs,
  lib,
  config,
  ...
}:
let
  systemctl = lib.getExe' config.systemd.package "systemctl";
in
{
  systemd = {
    # 30分の無操作で消灯して、そこから30秒でロックされます(`nixos/client/screen-lock.nix`)。
    # ラップトップは外に持ち出すためセキュリティを重視して、
    # デスクトップと違い猶予は短めにしています。
    user.services.screensaver-timeout = {
      description = "Set X screensaver timeout";
      serviceConfig = {
        Type = "oneshot";
        ExecStart = "${pkgs.xset}/bin/xset s 1800 30";
        Restart = "on-failure";
        RestartSec = "5s";
      };
      wantedBy = [ "graphical-session.target" ];
    };
    # 蓋を閉じたときは即時サスペンドせず、
    # 5分後にロックしてからサスペンド。
    # 移動中にすぐ開くケースに対応するための猶予。
    services.lid-close-lock = {
      description = "Lock screen and suspend after lid close delay";
      serviceConfig = {
        Type = "oneshot";
        ExecStart = lib.getExe (
          pkgs.writeShellApplication {
            name = "lid-close-lock-and-suspend";
            runtimeInputs = [
              config.systemd.package
              pkgs.coreutils
            ];
            # xss-lockがsleep inhibitor lockを取得するため、
            # ロッカーが起動するまでsuspendはブロックされます。
            # 念のためsleepも挟んでいます。
            text = ''
              loginctl lock-sessions
              sleep 1
              systemctl suspend
            '';
          }
        );
      };
    };
    timers.lid-close-lock = {
      description = "5-minute delay before locking on lid close";
      timerConfig = {
        OnActiveSec = "5min";
      };
    };
  };
  services = {
    # デフォルトの蓋を閉じたときの動作を無効化。
    logind.settings.Login.HandleLidSwitch = "ignore";
    acpid = {
      enable = true;
      # 蓋の開閉イベントでロックタイマを制御。
      lidEventCommands = ''
        case "$1" in
          *close)
            ${systemctl} start lid-close-lock.timer
            ;;
          *open)
            ${systemctl} stop lid-close-lock.timer 2>/dev/null || true
            ;;
        esac
      '';
    };
  };
}
