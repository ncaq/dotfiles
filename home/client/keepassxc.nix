{
  programs.keepassxc = {
    enable = true;
    settings = {
      # https://github.com/keepassxreboot/keepassxc/blob/develop/src/core/Config.cpp
      # 既定値と同じ項目は書かない。
      General = {
        AutoSaveAfterEveryChange = true; # パスワードを生成した後の保存忘れを防ぐ
        BackupBeforeSave = true;
        # 無いと起動のたびに設定の移行処理が走る。
        ConfigVersion = 2;
      };
      GUI = {
        ApplicationTheme = "dark";
        CheckForUpdates = false;
        ColorPasswords = true;
        MonospaceNotes = true;
        ToolButtonStyle = 2; # 0はアイコンのみ、1はテキストのみ、2はアイコンとテキスト
        TrayIconAppearance = "monochrome-light";
      };
      Security = {
        ClearClipboard = false;
        IconDownloadFallback = true;
        LockDatabaseIdle = false; # 信用できない場所ではシステム全体をロックする
      };
      Browser = {
        Enabled = true;
      };
    };
  };
}
