# Home Assistantの状態が空でも認証無しで管理者を作れないことと、
# 宣言したアカウントでログインできることを確認します
# (`nixos/host/seminar/home-assistant/account.nix`)。
#
# テストVMには秘密情報が無いので、起動した直後はアカウントがありません。
# 秘密情報の代わりに、テスト用のアカウントをホストのディレクトリへ置きます。
{
  lib,
  pkgs,
  config,
  ...
}:
let
  hass = config.containers.hass.config.services.home-assistant;
  inherit (config.local.homeAssistant) port hostName;
  origin = "http://[${config.machineAddresses.hass.guest6}]:${toString port}";
  storageDir = "${hass.configDir}/.storage";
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
  # 画面と同じ手順でログインして、最後にトークンを受け取ります。
  login = pkgs.writeShellApplication {
    name = "home-assistant-test-login";
    runtimeInputs = with pkgs; [
      curl
      jq
    ];
    text = ''
      client=https://${hostName}/
      post() {
        curl --fail --silent --show-error --max-time 10 --json "$2" "${origin}$1"
      }
      flow=$(jq --null-input --arg client "$client" \
        '{client_id: $client, redirect_uri: $client, handler: ["homeassistant", null]}')
      id=$(post /auth/login_flow "$flow" | jq --raw-output .flow_id)
      answer=$(jq --null-input --arg client "$client" --arg username "$1" --arg password "$2" \
        '{client_id: $client, $username, $password}')
      code=$(post "/auth/login_flow/$id" "$answer" |
        jq --raw-output --exit-status 'select(.type == "create_entry") | .result')
      curl --fail --silent --show-error --max-time 10 \
        --data-urlencode grant_type=authorization_code \
        --data-urlencode "client_id=$client" \
        --data-urlencode "code=$code" \
        "${origin}/auth/token" | jq --exit-status .access_token >/dev/null
    '';
  };
  # 画面で別のアカウントを足した後の状態にします。
  addOther = pkgs.writeShellApplication {
    name = "home-assistant-test-add-other";
    runtimeInputs = with pkgs; [
      jq
      moreutils
    ];
    text = ''
      cd ${storageDir}
      jq --slurpfile other ${account "other"} '.data.users += $other' auth_provider.homeassistant |
        sponge auth_provider.homeassistant
    '';
  };
in
if !(config.containers ? hass) then
  null
else
  {
    curl = lib.getExe pkgs.curl;
    jq = lib.getExe pkgs.jq;
    login = lib.getExe login;
    add_other = lib.getExe addOther;
    # 初期設定の画面が最初の管理者を作る時に送るものです。
    new_admin = "${pkgs.writeText "home-assistant-test-new-admin.json" (
      builtins.toJSON {
        name = "a";
        username = "a";
        password = "a";
        client_id = "https://${hostName}/";
        language = "en";
      }
    )}";
    account = "${account "declared"}";
    renamed_account = "${account "renamed"}";
    account_dir = "/run/home-assistant-account";
    auth_storage = "${storageDir}/auth";
    inherit origin password;
  }
