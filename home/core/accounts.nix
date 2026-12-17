# メールとカレンダーとアドレス帳のアカウントのうち、特定のクライアントに依らない部分です。
{ lib, config, ... }:
let
  address = "ncaq@ncaq.net";

  signer = config.local.keyHolder.signerFor address;

  thundermailHost = "mail.thundermail.com";

  # CalDAVとCardDAVのURLに入るのは、エイリアスではなくThundermailの基本のアドレスです。
  thundermailDavAccount = lib.escapeURL "ncaq@thundermail.com";
in
{
  # home-managerのgitのモジュールは、
  # SMTPのあるメールのアカウントを`sendemail`の設定として`git config`にも書きます。
  # 認証がOAuth2なので`git send-email`からは使えません。
  # 使えない設定を見せないように、出力から取り除きます。
  # 止めるためのオプションは無く、
  # 値を空で上書きしても空のセクションが残るので、
  # gitのモジュールの内部のオプションに`apply`を足して項目ごと消しています。
  options.programs.git.iniContent = lib.mkOption {
    apply = content: removeAttrs content [ "sendemail.${address}" ];
  };

  config.accounts = {
    email.accounts.${address} = {
      primary = true;
      inherit address;
      realName = "ncaq";
      # エイリアスのアドレスをそのままログイン名に使います。
      userName = address;
      # 認証はThundermailのOAuth2です。
      # パスワードやトークンは宣言できないので、クライアントの初回の起動でサインインします。
      imap = {
        host = thundermailHost;
        port = 993;
        authentication = "xoauth2";
      };
      smtp = {
        host = thundermailHost;
        port = 465;
        authentication = "xoauth2";
      };
      # アドレスに紐付く署名の鍵を持っていない環境では、GPGの設定を書きません。
      # 既定で署名しようとして送信に失敗しないようにするためです。
      gpg = lib.mkIf (signer != null) {
        # 主鍵の鍵IDを書きます。実際に署名する副鍵はクライアントとGnuPGが選びます。
        key = signer.primaryKey.keyId;
        signByDefault = true;
      };
    };

    # ユーザ名をメールと同じにしているのは、メールと同じサインインを使い回すためです。
    calendar.accounts.Thundermail.remote = {
      type = "caldav";
      url = "https://${thundermailHost}/dav/cal/${thundermailDavAccount}/default/";
      userName = address;
    };
    contact.accounts.Thundermail.remote = {
      type = "carddav";
      url = "https://${thundermailHost}/dav/card/${thundermailDavAccount}/default/";
      userName = address;
    };
  };
}
