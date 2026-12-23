{
  config,
  ...
}:
let
  homeDir = config.home.homeDirectory;
in
{
  xdg = {
    enable = true;
    autostart = {
      # 各モジュールが足す自動起動の項目を、ここでまとめて有効にします。
      enable = true;
    };
    userDirs = {
      # xdgディレクトリを日本語名称にせずにマジョリティな名称にするように明示的に設定。
      enable = true;
      createDirectories = true;

      desktop = "${homeDir}/Desktop";
      download = "${homeDir}/Downloads";

      # シンボリックリンクで管理するため、自動作成対象から外します。
      pictures = null;
      videos = null;

      # publicShareとtemplatesは何に使うべきなのか未だによくわからないので作らない。
      publicShare = null;
      templates = null;
    };
  };

  home.file = {
    # `GoogleDrive`は、ネイティブのLinuxでは`grive.nix`が、WSLでは`home/wsl/dir.nix`が用意します。
    "Pictures".source = config.lib.file.mkOutOfStoreSymlink "${homeDir}/GoogleDrive/Pictures";
  };
}
