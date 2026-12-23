{
  pkgs,
  lib,
  config,
  isClient,
  isWSL,
  osConfig,
  ...
}:
let
  inherit (osConfig.wsl) windowsAppData;
  alacrittyConfigFile = config.xdg.configFile."alacritty/alacritty.toml".source;
  # Windows環境(WSLではなく)では設定パスの場所は`%APPDATA%\alacritty\alacritty.toml`です。
  windowsAlacrittyConfigFile = "${windowsAppData}/alacritty/alacritty.toml";
in
# 手元の画面でAlacrittyを使う環境だけで読み込みます。
# WSLではホストのWindowsのAlacrittyへ設定ファイルを配るので含めます。
lib.mkIf (isClient || isWSL) {
  programs.alacritty = {
    # WSLではホストのWindowsのAlacrittyを使いますが、
    # 有効にしないと配る設定ファイルも生成されないので有効にします。
    # 軽いパッケージなのでWSLに入っても負担はあまりありません。
    # WindowsのAlacrittyはwingetでインストールする想定です。
    enable = true;
    # 画像表示対応版を選択。
    package = pkgs.alacritty-graphics;
    theme = "modus_vivendi";

    settings = {
      window = {
        decorations = "None";
        startup_mode = "Maximized";
      };
      font = {
        normal = {
          family = "FirgeNerd Console";
        };
        # DPIが固定計算されているため、
        # ホストにおおよそ見合ったフォントサイズにします。
        # 低解像度のホストでは小さめに、
        # 高解像度のホストでは大きめにします。
        # home-managerスタンドアロン構成では`osConfig`が`null`になるため、
        # `or`でデフォルト値にフォールバックします。
        size = if (osConfig.networking.hostName or "") == "creep" then 9 else 12;
      };
      # Windows環境で起動したときはWSLのシェルを起動するようにします。
      # WSLのalacrittyを起動することは考慮していません。
      terminal = lib.mkIf isWSL {
        shell = {
          program = "wsl.exe";
          args = [
            "-d"
            "NixOS"
          ];
        };
      };
      keyboard = {
        bindings = [
          {
            key = "C";
            mods = "Control|Shift";
            action = "Copy";
          }
          {
            key = "V";
            mods = "Control|Shift";
            action = "Paste";
          }
        ];
      };
    };
  };

  home.activation.deployAlacrittyConfigToWindows = lib.mkIf isWSL (
    # 設定を配る前のWindowsのAlacrittyはWSLのシェルを起動しませんが、
    # 最初の適用はWindows Terminalなどの他のターミナルから行えば済むので気にしません。
    lib.hm.dag.entryAfter [ "writeBoundary" ] ''
      if [ -d ${lib.escapeShellArg windowsAppData} ]; then
        $DRY_RUN_CMD mkdir -p "$(dirname ${lib.escapeShellArg windowsAlacrittyConfigFile})"
        $DRY_RUN_CMD install -m 0644 \
          ${lib.escapeShellArg alacrittyConfigFile} \
          ${lib.escapeShellArg windowsAlacrittyConfigFile}
      else
        $DRY_RUN_CMD echo "Windows AppData directory is not mounted: ${windowsAppData}" >&2
      fi
    ''
  );
}
