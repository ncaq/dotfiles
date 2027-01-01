# Home Assistantの状態が空でも認証無しで管理者を作れないことと、
# 宣言したアカウントでログインできることを確認します(`account.nix`)。
#
# テストには秘密情報が無いので、起動した直後はアカウントがありません。
# 秘密情報の代わりに、テスト用のアカウントをホストが渡すディレクトリへ置きます。
{
  lib,
  localLib,
  testers,
  seminar,
}:
let
  container = import ./test/container.nix { inherit localLib testers seminar; };
  inherit (seminar.config.local.homeAssistant) port;
in
container.runTest {
  name = "account";
  script = ./account.test.py;
  symbols = [
    "hass"
    "host"
  ];
  args = {
    # 宣言するアカウントと、画面で足すアカウントと、宣言のユーザ名を変えた後のアカウントです。
    accounts = lib.genAttrs [ "declared" "other" "renamed" ] container.account;
    account_file = container.accountFile;
    storage_dir = container.storageDir;
    address = container.address.guest6;
    inherit port;
    client_id = container.clientId;
    inherit (container) password;
  };
}
