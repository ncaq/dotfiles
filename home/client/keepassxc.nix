{
  programs.keepassxc = {
    enable = true;
    settings = {
      # https://github.com/keepassxreboot/keepassxc/blob/develop/src/core/Config.cpp
      General = {
        AutoReloadOnChange = true;
        AutoSaveAfterEveryChange = true; # パスワードを生成した後の保存忘れを防ぐ
        AutoSaveOnExit = true;
        BackupBeforeSave = true;
        ConfigVersion = 2;
        OpenPreviousDatabasesOnStartup = true;
        RememberLastDatabases = true;
        RememberLastKeyFiles = true;
        ShowToolbar = true;
        SingleInstance = true;
        UseGroupIconOnEntryCreation = true;
      };
      GUI = {
        AdvancedSettings = true;
        ApplicationTheme = "dark";
        CheckForUpdates = false;
        ColorPasswords = true;
        EntryListColumnSizes = "400, 350, 1000";
        HidePreviewPanel = false;
        HideUsernames = false;
        Language = "system";
        MinimizeOnClose = false;
        MinimizeOnStartup = false;
        MinimizeToTray = false;
        MonospaceNotes = true;
        ShowTrayIcon = false;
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
