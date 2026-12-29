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
  inherit (seminar) pkgs;
  container = import ./test/container.nix {
    inherit
      lib
      localLib
      testers
      seminar
      ;
  };
  inherit (seminar.config.local.homeAssistant) port hostName;
  password = "correct horse battery staple";
  account =
    username:
    pkgs.runCommand "home-assistant-test-account-${username}.json"
      {
        nativeBuildInputs = with pkgs; [
          jq
          mkpasswd
        ];
      }
      ''
        hash=$(printf '%s' ${lib.escapeShellArg password} | mkpasswd --stdin --method=bcrypt --rounds=5)
        jq --null-input --arg username ${username} --arg hash "$hash" \
          '{username: $username, password: ($hash | @base64)}' >$out
      '';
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
    accounts = lib.genAttrs [ "declared" "other" "renamed" ] account;
    account_file = "/run/home-assistant-account/account.json";
    storage_dir = "${container.hass.services.home-assistant.configDir}/.storage";
    address = container.address.guest6;
    inherit port;
    client_id = "https://${hostName}/";
    inherit password;
  };
}
