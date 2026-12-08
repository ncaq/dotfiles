{ pkgs, ... }:
{
  i18n.inputMethod = {
    enable = true;
    type = "fcitx5";
    fcitx5.addons = with pkgs; [
      fcitx5-gtk
      fcitx5-mozc-ut
      qt6Packages.fcitx5-configtool
    ];
  };

  xdg.configFile = {
    # fcitx5はhome-managerのsystemdユーザサービス`fcitx5-daemon`で起動します。
    # パッケージ自身のXDG Autostartエントリも残っていると二重に起動するため、
    # 同名のエントリを`Hidden=true`で上書きして無効化します。
    "autostart/org.fcitx.Fcitx5.desktop".text = ''
      [Desktop Entry]
      Hidden=true
    '';
    # profileは頻繁にfcitxが自動で書き換えるため、強制的に上書きする
    "fcitx5/profile" = {
      force = true;
      text = ''
        [Groups/0]
        # Group Name
        Name=デフォルト
        # Layout
        Default Layout=us-dvorak
        # Default Input Method
        DefaultIM=keyboard-us-dvorak
        [Groups/0/Items/0]
        # Name
        Name=mozc
        # Layout
        Layout=
        [Groups/0/Items/1]
        # Name
        Name=keyboard-us-dvorak
        # Layout
        Layout=
        [GroupOrder]
        0=デフォルト
      '';
    };
  };

  home.packages = with pkgs; [
    # Emacsのmozc.elが変換サーバと話すための`mozc_emacs_helper`。
    # nixpkgs 26.11で`mozc`から`emacs-mozc`へ分かれた。
    # ヘルパは変換サーバのパスをビルド時に埋め込んでいて、
    # 動いているサーバの実行ファイルがそのパスと違うと繋がない。
    # fcitx5-mozc-utが起動するのと同じUT辞書入りのサーバを指すようにビルドする。
    (emacs-mozc.override { mozc = mozc-ut; })
  ];
}
