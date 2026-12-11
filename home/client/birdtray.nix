# Birdtrayの設定です。
#
# LinuxのThunderbirdはシステムトレイに常駐できないので、
# Birdtrayでトレイにアイコンを出して、受信トレイの未読の数を表示します。
#
# 設定はこのファイルで変えます。
# 設定ファイルは読み込み専用の`/nix/store`へのリンクなので、
# Birdtrayの画面から設定を変えても、保存に失敗してエラーのダイアログが出ます。
{
  pkgs,
  lib,
  config,
  ...
}:
let
  thunderbird = config.programs.thunderbird;

  defaultProfile = lib.findFirst (profile: profile.isDefault) (throw "Thunderbirdの既定のプロファイルがありません") (
    lib.attrValues thunderbird.profiles
  );

  # Thunderbirdで使うIMAPのアカウントの、受信トレイの概要ファイルです。
  # Birdtrayはこのファイルを読んで未読の数を数えます。
  # home-managerのThunderbirdのモジュールは、アカウントの属性名のsha256をIDにして、
  # メールの保存先を`ImapMail/<ID>`にします。
  inboxSummaries =
    lib.mapAttrsToList
      (
        name: _:
        "${config.home.homeDirectory}/.thunderbird/${defaultProfile.name}/ImapMail/${builtins.hashString "sha256" name}/INBOX.msf"
      )
      (
        lib.filterAttrs (
          _: account: account.thunderbird.enable && account.imap != null
        ) config.accounts.email.accounts
      );

  # Emacsのmodus-vivendiテーマの`red`です。暗いトレイの上でも数字が読めます。
  unreadColor = "#ff5f59";

  # Birdtrayは設定ファイルに無い項目を、偽か0か空文字として読みます。
  # なので、そうではない値にする項目だけを書きます。
  # ウィンドウを隠す機能やThunderbirdを起動する機能は、どれも書かずに無効のままにします。
  # アイコンは書かなければ組み込みのものが使われます。
  settings = {
    accounts = map (path: {
      inherit path;
      color = unreadColor;
    }) inboxSummaries;
    "common/showunreademailcount" = true;
    "common/defaultcolor" = unreadColor;
    # 数字をmodus-vivendiの背景色の黒で縁取って、アイコンの絵柄から浮かせます。
    # 幅は128pxのアイコンの上での太さです。
    "common/bordercolor" = "#000000";
    "common/borderwidth" = 12;
    # Qt 5の太さの値で、75が太字です。
    "common/notificationfontweight" = 75;
    "advanced/notificationfontminsize" = 4;
    "advanced/notificationfontmaxsize" = 512;
    "advanced/unreadopacitylevel" = 0.75;
    # 概要ファイルの変更を検知してから読み直すまでに待つミリ秒です。
    "advanced/watchfiletimeout" = 150;
    # 以下の3つは、ウィンドウを隠す機能やThunderbirdを起動する機能を有効にした時に使われます。
    "advanced/tbcmdline" = [ "${thunderbird.finalPackage}/bin/thunderbird" ];
    "advanced/tbprocessname" = "thunderbird";
    "advanced/tbwindowmatch" = " Mozilla Thunderbird";
  };
in
{
  home.packages = [ pkgs.birdtray ];
  xdg = {
    autostart.entries = [ "${pkgs.birdtray}/share/applications/com.ulduzsoft.Birdtray.desktop" ];
    configFile."birdtray-config.json" = {
      text = builtins.toJSON settings;
      # 手で作った設定ファイルが残っているホストでも、衝突で止まらずに置き換えます。
      force = true;
    };
  };
}
