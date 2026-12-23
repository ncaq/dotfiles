{ pkgs, config, ... }:
let
  # AC電源時はスクリーンセーバのタイムアウト(`screen-lock-time.nix`)より後に消灯させて、
  # ロックの起点をnotifierにします(`nixos/client/screen-lock.nix`)。
  acTimeout = 30 * 60 + 30;
  # バッテリ時は省電力を優先して、スクリーンセーバのタイムアウトより先に消灯させます。
  battTimeout = 15 * 60;
in
{
  systemd.user.services.dpms-timeout = {
    description = "Configure screen saver and DPMS timeout";
    serviceConfig = {
      ExecStart = pkgs.lib.getExe (
        pkgs.writeShellApplication {
          name = "dpms-timeout";
          runtimeInputs = [
            config.services.upower.package
            pkgs.gnugrep
            pkgs.xset
          ];
          text = ''
            # 頻繁なxset呼び出しを避けるため、状態が変わったときのみDPMSを更新する。
            current_state=""
            set_dpms() {
              if upower -i /org/freedesktop/UPower | grep -q "on-battery:.*yes"; then
                new_state="battery"
              else
                new_state="ac"
              fi
              if [ "$new_state" != "$current_state" ]; then
                current_state="$new_state"
                if [ "$current_state" == "battery" ]; then
                  xset dpms ${toString battTimeout} ${toString battTimeout} ${toString battTimeout}
                else
                  xset dpms ${toString acTimeout} ${toString acTimeout} ${toString acTimeout}
                fi
              fi
            }
            set_dpms
            upower --monitor | grep "battery" | while read -r _line; do
              set_dpms
            done
          '';
        }
      );
      Restart = "always";
      RestartSec = "10s";
    };
    wantedBy = [ "graphical-session.target" ];
  };
}
