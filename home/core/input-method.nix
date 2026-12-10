{
  lib,
  config,
  pkgs,
  ...
}:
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

  # XDG Autostartのアプリはsystemdのユニットとして起動されるので、
  # シェルの初期化で設定される環境変数を受け取れません。
  # 以下の2つが揃わないとGTKアプリがfcitx5の入力モジュールを使わず、
  # 自動起動したClaude Desktopで日本語入力ができませんでした。

  # home-managerは入力メソッドの環境変数を`home.sessionVariables`にだけ設定します。
  # home-managerが決めた値をそのまま`environment.d`にも書き出します。
  systemd.user.sessionVariables = lib.getAttrs [
    "GTK_IM_MODULE"
    "QT_IM_MODULE"
    "XMODIFIERS"
    "SDL_IM_MODULE"
    "GLFW_IM_MODULE"
  ] config.home.sessionVariables;

  # nixpkgsのGTKは入力モジュールの一覧`immodules.cache`を、
  # `NIX_PROFILES`に並ぶプロファイルの`etc/gtk-3.0`から探すように変更されています。
  # `NIX_PROFILES`はNixOSがシェルの初期化で設定するので、
  # Xセッションの開始時にsystemdユーザマネージャへ取り込みます。
  xsession.importedVariables = [ "NIX_PROFILES" ];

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
