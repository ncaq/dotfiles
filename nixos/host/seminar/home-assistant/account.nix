/**
  Home Assistantの初期設定を閉じて、ログインするアカウントを宣言する。

  上流の初期設定は、利用者が居ない間は認証無しで最初の管理者を作れる。
  インターネットに公開しているので、状態を失ったり作り直したりした時に、
  他人が先に管理者になれてしまう。
  起動する前に初期設定を済ませたことにして、入口ごと無くす。

  代わりに、宣言したアカウントを状態のファイルへ書き込む。
  利用者がまだ居なければ、そのアカウントの持ち主を所有者として作る。
  パスワードは画面で変えても、次に起動した時に宣言した値へ戻る。
  画面で足した他のアカウントは消さない。

  ワンタイムパスワードは宣言していない。
  状態を作り直した時は、パスワードだけで入れるので、ログインしたらすぐに設定し直す。
  自宅の位置なども画面で設定し直す。
*/
{
  lib,
  pkgs,
  config,
  hardening,
  ...
}:
let
  inherit (config.local.homeAssistant) updateStorage;
  templateName = "home-assistant-account.json";
  accountDir = "/run/home-assistant-account";
  accountFile = "${accountDir}/account.json";

  finishOnboarding = pkgs.writeText "home-assistant-finish-onboarding.jq" ''
    .data.done = ["user", "core_config", "analytics", "integration"]
  '';
  # Home Assistantはユーザ名の大文字と小文字を区別しない。
  setAccount = pkgs.writeText "home-assistant-set-account.jq" ''
    $account[0] as $declared
    | .data.users = (
        (.data.users // [])
        | map(select((.username | ascii_downcase) != ($declared.username | ascii_downcase)))
        + [$declared]
      )
  '';
  # アカウントがあるだけでも、ログインした時に利用者が作られるが、所有者にはならない。
  # 所有者が居ないと、他の利用者のパスワードを画面から変えられない。
  # 既に居る利用者には触らない。
  createOwner = pkgs.writeText "home-assistant-create-owner.jq" ''
    $account[0].username as $username
    | ${builtins.toJSON (builtins.hashString "md5" "home-assistant-owner")} as $id
    | if any(.data.users[]?; .system_generated | not) then
        .
      else
        .data.groups //= [{id: "system-admin", name: "Administrators"}]
        | .data.refresh_tokens //= []
        | .data.users += [{
            id: $id,
            group_ids: ["system-admin"],
            is_owner: true,
            is_active: true,
            name: $username,
            system_generated: false,
            local_only: false
          }]
        | .data.credentials += [{
            id: $id,
            user_id: $id,
            auth_provider_type: "homeassistant",
            auth_provider_id: null,
            data: {username: $username}
          }]
      end
  '';
  writeStorage = pkgs.writeShellApplication {
    name = "home-assistant-write-account-storage";
    text = ''
      ${lib.getExe updateStorage} onboarding --from-file ${finishOnboarding}
      if [[ -e ${accountFile} ]]; then
        ${lib.getExe updateStorage} auth_provider.homeassistant \
          --slurpfile account ${accountFile} --from-file ${setAccount}
        ${lib.getExe updateStorage} auth \
          --slurpfile account ${accountFile} --from-file ${createOwner}
      else
        echo 'アカウントの秘密情報がありません。宣言したアカウントを書き込まずに起動します' >&2
      fi
    '';
  };
in
{
  # 秘密情報を`--load-credential`で直に渡すと、展開に失敗した時にコンテナごと起動できない。
  # 家電の自動化は、アカウントが書き込めなくても動かし続けたい。
  # ホストのユニットがディレクトリへ書き出して、コンテナにはそのディレクトリだけを渡す。
  systemd = {
    tmpfiles.rules = [ "d ${accountDir} 0700 hass hass -" ];
    services = {
      home-assistant-account = {
        description = "Provide the Home Assistant account to its container";
        wantedBy = [ "multi-user.target" ];
        serviceConfig = hardening.unixSocket // {
          Type = "oneshot";
          RemainAfterExit = true;
          User = "hass";
          Group = "hass";
          LoadCredential = "account:${config.sops.templates.${templateName}.path}";
          ExecStart = "${lib.getExe' pkgs.coreutils "install"} --mode=0400 %d/account ${accountFile}";
          ReadWritePaths = [ accountDir ];
        };
      };
      "container@hass" = {
        wants = [ "home-assistant-account.service" ];
        after = [ "home-assistant-account.service" ];
      };
    };
  };

  containers.hass = {
    local.idmapBindMounts.${accountDir}.hostPath = accountDir;
    config.systemd.services = {
      home-assistant.preStart = lib.getExe writeStorage;
      # LANの機器と直に話すので、乗っ取られた時に、
      # 同じユーザのHome Assistantのアカウントまで読まれないようにする。
      matterjs-server.serviceConfig.InaccessiblePaths = [ accountDir ];
    };
  };

  sops = {
    templates.${templateName} = {
      content = builtins.toJSON {
        username = config.sops.placeholder."home-assistant-username";
        password = config.sops.placeholder."home-assistant-password-hash";
      };
      restartUnits = [
        "home-assistant-account.service"
        "container@hass.service"
      ];
    };
    # パスワードを変える時は、以下の出力を`sops secrets/seminar/home-assistant.yaml`で`password_hash`に入れる。
    # Home Assistantはbcryptのハッシュを、さらにbase64にして持つ。
    # ```
    # nix shell nixpkgs#mkpasswd --command mkpasswd --method=bcrypt --rounds=12 | tr -d '\n' | base64 --wrap=0
    # ```
    secrets = {
      "home-assistant-username" = {
        sopsFile = ../../../../secrets/seminar/home-assistant.yaml;
        key = "username";
      };
      "home-assistant-password-hash" = {
        sopsFile = ../../../../secrets/seminar/home-assistant.yaml;
        key = "password_hash";
      };
    };
  };
}
