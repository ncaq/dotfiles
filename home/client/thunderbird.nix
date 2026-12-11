# Thunderbirdの設定です。
#
# アカウントのうちクライアントに依らない部分は`../core/accounts.nix`に書いて、
# ここではThunderbirdで使うことだけを宣言します。
# home-managerがアカウントの設定を`user.js`に書くので、
# 画面でアカウントの設定を変えても再起動で戻ります。
#
# アプリ全体の設定はポリシーに書きます。
#
# 以下は宣言できないので、プロファイルを作り直した時に手で行います。
#
# - Thundermailへのサインイン
# - Googleへのサインイン
# - 自分の公開鍵を鍵マネージャへ取り込むこと。
#   秘密鍵はGnuPGが持ちますが、
#   Thunderbirdは署名する副鍵を自分の鍵束の公開鍵から選ぶので取り込まないと署名できません
# - カレンダータブの表示を多週に切り替えること。
#   最初の表示は週に決まっていて、選んだ表示は`xulstore.json`に保存される状態です
{ pkgs, lib, ... }:
let
  # 整数は種類を明示しないと、0と1が真偽値として書かれることがあります。
  policyPref =
    status: value:
    {
      Value = value;
      Status = status;
    }
    // lib.optionalAttrs (builtins.isInt value) { Type = "number"; };

  # 画面から変えた値が優先されるように、固定せずに既定値として書きます。
  defaultPref = policyPref "default";

  generalPrefs = {
    "accessibility.typeaheadfind.manual" = false;
    "browser.aboutConfig.showWarning" = false;
    "calendar.timezone.local" = "Asia/Tokyo";
    # 返信は引用の上に書きます。
    # 画面でアカウントを作るとThunderbirdが1を入れますが、
    # `user.js`で作ったアカウントにはprefの既定値の0が効くので、明示します。
    "mail.identity.default.reply_on_top" = 1;
    "mail.shell.checkDefaultClient" = false; # 既定のクライアント確認は宣言的に設定している
    "mail.showCondensedAddresses" = false; # 完全なアドレス表示
    "mail.spam.manualMark" = true; # 迷惑メールとマークしたら迷惑メールフォルダへ移動
    "mail.uidensity" = 0; # コンパクト表示
    "mailnews.default_news_sort_order" = 1;
    "mailnews.default_sort_order" = 1; # 昇順ソート
    "mailnews.message_display.disable_remote_image" = false; # リモート画像表示
  };

  # Provider for Google CalendarがサインインするGoogleアカウントです。
  googleAccount = "ncaq@ncaq.net";

  # Provider for Google Calendarで読むカレンダーとToDoリストです。表示する順に並べます。
  googleCalendars = [
    {
      id = "google_holiday_ja";
      name = "日本の祝日";
      color = "#42d692";
      calendar = "ja.japanese#holiday@group.v.calendar.google.com";
    }
    {
      id = "google_primary";
      name = "Googleカレンダー";
      color = "#9fc6e7";
      calendar = googleAccount;
    }
    {
      id = "google_semakan";
      name = "Semakan";
      color = "#cd74e6";
      calendar = "b25ecf0c8abbbebd95288b6a9ccfdcffeaad57698c827eaccf56bf733df466ae@group.calendar.google.com";
    }
    {
      id = "google_plus_zero_personal";
      name = "haneda.junya@plus-zero.co.jp";
      color = "#cca6ac";
      calendar = "haneda.junya@plus-zero.co.jp";
    }
    {
      id = "google_plus_zero_shared";
      name = "calendar@plus-zero.co.jp";
      color = "#f691b2";
      calendar = "calendar@plus-zero.co.jp";
    }
    {
      id = "google_connpass";
      name = "connpass参加イベント";
      color = "#a47ae2";
      calendar = "00mnshn38olmf8q7eojoo75cdisdblbh@import.calendar.google.com";
    }
    {
      id = "google_doorkeeper";
      name = "Doorkeeper イベント";
      color = "#b99aff";
      calendar = "39f51uo9jqb9uhious3mk7e1jp1ba7uo@import.calendar.google.com";
    }
    {
      id = "google_bluearchive";
      name = "「ブルーアーカイブ」イベントカレンダー";
      color = "#b99aff";
      calendar = "c_s21vfhecppph095g7b3n63iu00@group.calendar.google.com";
      # 複数日にまたがる予定が多く、月と多週の表示では他の予定が埋もれます。
      hideInMonthView = true;
    }
    {
      id = "google_tasks_default";
      name = "デフォルト リスト";
      color = "#FF6666";
      tasks = "MDAyMDk1OTgzMzg4OTIxODM2Njc6MDow";
    }
    {
      id = "google_tasks_routine";
      name = "定期 リスト";
      color = "#FFFFCC";
      tasks = "TlkzdVY5WXhwRjRWdWozTg";
    }
  ];

  # カレンダーの登録はprefなので、ポリシーから既定値として書けます。
  # 画面からカレンダーを消しても、再起動するとここに書いたものは戻ります。
  # `gdata`はアドオンの128系が登録する種類の名前です。
  # 作り直された次の系列では種類の名前が変わるので、その時は書き直す必要があります。
  googleCalendarPrefs = lib.mergeAttrsList (
    map (
      entry:
      let
        branch = "calendar.registry.${entry.id}";
        query =
          if entry ? tasks then
            "tasks=${lib.escapeURL entry.tasks}"
          else
            "calendar=${lib.escapeURL entry.calendar}";
      in
      {
        "${branch}.type" = "gdata";
        "${branch}.uri" = "googleapi://${googleAccount}/?${query}";
        "${branch}.name" = entry.name;
        "${branch}.color" = entry.color;
        "${branch}.calendar-main-in-composite" = true;
      }
    ) googleCalendars
  );

  # Thunderbirdがカレンダーの色のCSS変数の名前を作る時のIDの変換です。
  # 小文字にして、英数字以外の文字を、空白は`_`に、他は`-ux<文字コードの16進数>-`に置き換えます。
  calendarCssId =
    id:
    lib.concatMapStrings (
      char:
      if builtins.match "[a-z0-9]" char != null then
        char
      else if char == " " then
        "_"
      else
        "-ux${lib.toLower (lib.toHexString (lib.strings.charToInt char))}-"
    ) (lib.stringToCharacters (lib.toLower id));

  # `hideInMonthView`を付けたカレンダーの予定を、カレンダータブの月と多週の表示からだけ隠すCSSです。
  # 多週の表示は月の表示と同じ要素で作られるので、同じセレクタで両方に効きます。
  # メール画面の「予定」の一覧には残します。
  # カレンダーを表示するかどうかの設定は両方で共通の1つしか無いので、CSSで分けます。
  # 月の表示の予定の要素は、style属性でカレンダーごとの色のCSS変数を参照するので、
  # その名前を目印にして、要素を包むリストの項目ごと隠します。
  # 「予定」の一覧は別の要素で作られるので、このセレクタには当たりません。
  # 画面からは切り替えられません。
  # 週と日の表示は対象にしません。
  # 時間指定の予定の位置と幅は重なりからJavaScriptが計算していて、
  # 隠しても幅が詰まらず、残った予定が細い列に押し込められたままになるためです。
  hiddenCalendarCss = lib.concatMapStrings (entry: ''
    li:has(> calendar-month-day-box-item[style*="--calendar-${calendarCssId entry.id}-backcolor"]) {
      display: none !important;
    }
  '') (lib.filter (entry: entry.hideInMonthView or false) googleCalendars);
in
{
  accounts = {
    email.accounts."ncaq@ncaq.net".thunderbird.enable = true;
    calendar.accounts.Thundermail.thunderbird = {
      enable = true;
      color = "#996633";
    };
    contact.accounts.Thundermail.thunderbird.enable = true;
  };

  programs.thunderbird = {
    enable = true;
    languagePacks = [ "ja" ];
    policies = {
      # [policy-templates](https://thunderbird.github.io/policy-templates/)
      ExtensionSettings = {
        # Provider for Google Calendar
        # GoogleのToDoリストはCalDAVでは読めないので、このアドオンを使います。
        # managed storageに対応していないので、アドオン自体の設定はポリシーでは書けません。
        "{a62ef8ec-5fdc-40c2-873c-223b8a6925cc}" = {
          installation_mode = "normal_installed";
          install_url = "https://addons.thunderbird.net/thunderbird/downloads/latest/provider-for-google-calendar/latest.xpi";
        };
      };
      Preferences = lib.mapAttrs (_: defaultPref) (generalPrefs // googleCalendarPrefs) // {
        # 週を月曜始まりにします。
        # カレンダーは起動時に、ロケールの週の開始日で既定値を上書きします。
        # 既定値として書いても日本語では日曜に戻されるので、ユーザの値として書きます。
        # 起動のたびに書かれるので、画面から変えても再起動で戻ります。
        "calendar.week.start" = policyPref "user" 1;
      };
    };
    profiles.default = {
      isDefault = true;
      # 秘密鍵をプロファイルに入れずに、GnuPGが持つ鍵で署名と復号をします。
      withExternalGnupg = true;
      # ポリシーで登録したカレンダーはhome-managerが知らないので、IDをそのまま並べます。
      calendarAccountsOrder = map (entry: entry.id) googleCalendars ++ [ "Thundermail" ];
      # `userChrome.css`を読み込ませます。
      # `toolkit.`で始まるprefはポリシーの`Preferences`では書けないので、`user.js`に書きます。
      settings."toolkit.legacyUserProfileCustomizations.stylesheets" = true;
      userChrome = ''
        /* 3列のレイアウトで、メールの一覧と本文の幅を半分ずつにします。
         * 本文の幅の既定値は固定の54emで、広い画面では一覧ばかりが広くなるためです。
         * ペインの幅は`xulstore.json`に保存される状態で、宣言する手段が無いので、
         * 既定値の方をCSSで変えます。
         * ユーザのスタイルシートはアプリのスタイルシートに負けるので、`!important`を付けます。
         * 仕切りを動かすとThunderbirdが`body`のstyle属性に幅を書くので、
         * 書かれていない時だけ効かせて、動かした後の幅はThunderbirdに任せます。 */
        body.layout-vertical:not([style*="--messagePaneSplitter-width"]) {
          --messagePaneSplitter-width: calc((100vw - var(--folderPaneSplitter-width)) / 2) !important;
        }
      ''
      + hiddenCalendarCss;
    };
  };

  xdg.autostart.entries = [ "${pkgs.birdtray}/share/applications/com.ulduzsoft.Birdtray.desktop" ];
  home.packages = [ pkgs.birdtray ];
}
