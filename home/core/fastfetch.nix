# fastfetchの設定です。
# konokaのshow-fastfetchプラグインがClaude Codeのセッションの開始時に見せる項目も、
# この設定に従います。
{
  programs.fastfetch = {
    enable = true;
    settings = {
      "$schema" = "https://github.com/fastfetch-cli/fastfetch/raw/master/doc/json_schema.json";
      logo = "none";
      modules = [
        "title"
        {
          type = "custom";
          outputColor = "#FF00FF";
          format = "Core Software";
        }
        "os"
        "kernel"
        "bios"
        "bootmgr"
        "initsystem"
        "lm"
        "shell"
        "de"
        "wm"
        "terminal"
        "terminalfont"
        "terminalsize"
        "terminaltheme"
        "locale"
        "users"
        {
          type = "custom";
          outputColor = "#FF00FF";
          format = "Core Hardware";
        }
        "host"
        "board"
        "tpm"
        {
          type = "custom";
          outputColor = "#FF00FF";
          format = "Computing";
        }
        "cpu"
        "gpu"
        "vulkan"
        "opengl"
        "opencl"
        "memory"
        "swap"
        "disk"
        {
          type = "custom";
          outputColor = "#FF00FF";
          format = "Network";
        }
        "localip"
        "dns"
        "wifi"
        "bluetooth"
        "bluetoothradio"
        {
          type = "custom";
          outputColor = "#FF00FF";
          format = "Output";
        }
        "display"
        "brightness"
        "font"
        "sound"
        {
          type = "custom";
          outputColor = "#FF00FF";
          format = "Input";
        }
        "keyboard"
        "mouse"
        "camera"
        "gamepad"
        {
          type = "custom";
          outputColor = "#FF00FF";
          format = "Current State";
        }
        "battery"
        "poweradapter"
        "datetime"
        "uptime"
      ];
    };
  };
}
