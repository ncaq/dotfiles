{
  pkgs,
  lib,
  config,
  ...
}:
let
  inherit (config.services.pass-secret-service) storePath;
  inherit (config.programs.password-store.settings) PASSWORD_STORE_KEY;

  # Forgejoの組み込みのSSHサーバのホスト鍵。
  # tailnet越しに接続したbulletの`~/.ssh/known_hosts`に記録されていたものです。
  # Forgejoがホスト鍵を作り直したら、ここも書き換えてください。
  knownHosts = pkgs.writeText "forgejo-known-hosts" ''
    [ssh.forgejo.ncaq.net]:2222 ssh-rsa AAAAB3NzaC1yc2EAAAADAQABAAACAQDZMDRd8KNSO02oHTSFcoQTE7y82nUNj0FbLwW0YWMYwsSrtrwQII/jbLwCwYJvayQI79Fcush4HVZcQVuRnnj4DNIzhfJXMiAjYCrX353DkkN4czIAQkxynL91zcYPkH9VvPmGHAEcT/2SxgWKvhC1u8k+s2obPT/fFQHwrbJC0+rC0wcp9Jo3y7rvvdJ1dryJEo7GCS6ojgYeTNENuCi9UO7D7RpDxRkW1nCIXenIyOj6VnZuCDQvTeElHhPxpYOTYzCqDHWwOwurv98GMGAbJl8KURKmKAOYx45F9ODKz512OV2zwlIR/+v5ybDmJbywTf4iSnalaGHQfwuWOLwL23Tea7bsCD5b1/JiZn4TmK746a/Oky/6I+lpRBmkShhml02jLsHhS6L1HsE6f8hrGmKP/uUWiIdhEpEWHLW4cXJeiPJdGSFln5xr6/lrsfOpcSvW7Xy3rssRXMjOpanj20UtHOk56Xmpy0TjB67L1DvumMEVSafLU8pbHJNAZ1otuHLDUVGUTFUg5sLKLWR8EluCxZK5E8aTPMGThUMIXEwLsGmy1bkcXH4ttJij+c0qCu3qM6K6mA4E4lWZGAQTEk5LRC9A4zy1GIFSonoOLrpgyTimBkZfyR0BstL5B4BIG6EFtqbjsoOML11ZEylNoxrP6x6aAliVBiqA6d+XNw==
  '';

  # sopsで復号化したトークンをpassのエントリとして再暗号化して配置します。
  # 内容が変化した時のみ書き換えて実行の度に差分が出るのを避けます。
  syncTokenToPass = pkgs.writeShellApplication {
    name = "sync-forgejo-token-to-pass";
    runtimeInputs = with pkgs; [
      coreutils
      diffutils
      gnupg
    ];
    text = ''
      src="${config.sops.secrets."forgejo/token/normal".path}"
      dst="${storePath}/forgejo.ncaq.net/ncaq.gpg"
      mkdir -p "$(dirname "$dst")"
      if [ ! -e "$dst" ] || ! gpg --batch --quiet --decrypt "$dst" \
         | cmp -s - "$src"; then
        gpg \
          --batch --yes --trust-model always \
          --encrypt --recipient ${PASSWORD_STORE_KEY} \
          --output "$dst" "$src"
      fi
    '';
  };
in
lib.mkMerge [
  {
    programs.ssh.settings."ssh.forgejo.ncaq.net" = {
      Port = 2222;
      User = "forgejo";
      # ホスト鍵は宣言的に置いたものだけを信用します。
      # 既定の`~/.ssh/known_hosts`はpasswd上のホームで展開されるので、
      # MuseのVMのようにそこが永続しない環境では記録が消えて、
      # ttyの無い場所からの接続が確認を求められて失敗します。
      # 初回に見た鍵を受け入れる運用も、経路上の相手の鍵に気付けないので避けます。
      UserKnownHostsFile = toString knownHosts;
      StrictHostKeyChecking = "yes";
    }
    //
      lib.optionalAttrs
        (
          config.local.keyHolder.capabilities.authenticate
          && config.services.gpg-agent.enable
          && config.services.gpg-agent.enableSshSupport
        )
        {
          # 認証副鍵を持ちgpg-agentのSSHサポートが有効な環境では、
          # systemdのuser unitが動かず`SSH_AUTH_SOCK`が伝わらないことがあるので、
          # gpg-agentのソケットを直接指します。
          # 条件はuser unitが動くかどうかまでは見ていません。
          # `/run/user/<uid>`がある環境ではソケットが
          # `$XDG_RUNTIME_DIR/gnupg/S.gpg-agent.ssh`に置かれるため、
          # このパスでは届かなくなります。
          # home-managerにソケットのパスを示すオプションは無いので、
          # そうした環境がholderを名乗るようになったら条件かパスを見直してください。
          # 転送されたagentもこのホストでは使われなくなりますが、
          # agent転送は許可していないので問題ありません。
          IdentityAgent = "${config.programs.gpg.homedir}/S.gpg-agent.ssh";
        };
  }
  # `https`エンドポイントへのアクセス時に、
  # gitのcredential helperのpass-git-helperが、passに格納されたトークンを返します。
  # passのトークンは暗号鍵が無いと復号できないので、`pass.nix`と同じ条件で有効にします。
  (lib.mkIf config.local.keyHolder.capabilities.encrypt {
    programs.git.settings.credential."https://forgejo.ncaq.net" = {
      helper = "!${pkgs.pass-git-helper}/bin/pass-git-helper $@";
      useHttpPath = false;
      username = "ncaq";
    };

    home.packages = [ pkgs.pass-git-helper ];

    xdg.configFile."pass-git-helper/git-pass-mapping.ini".text = ''
      [forgejo.ncaq.net*]
      target=forgejo.ncaq.net/ncaq
      username=ncaq
    '';

    sops.secrets."forgejo/token/normal" = {
      sopsFile = ../../secrets/forgejo.yaml;
      key = "token/normal";
      mode = "0400";
    };

    # boot時にsops-nixのシークレット展開が完了してからトークンを同期します。
    # boot時のactivationはシステムサービス経由で実行されるため、
    # ユーザのsystemdデーモンと同期できず、
    # activationスクリプトではシークレットの存在を保証できません。
    systemd.user.services.forgejo-token-to-pass = {
      Unit = {
        Description = "Sync Forgejo token from sops-nix secrets into pass";
        After = [ "sops-nix.service" ];
        Wants = [ "sops-nix.service" ];
      };
      Service = {
        Type = "oneshot";
        ExecStart = lib.getExe syncTokenToPass;
      };
      Install = {
        WantedBy = [ "default.target" ];
      };
    };
  })
]
