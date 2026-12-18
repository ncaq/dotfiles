{
  pkgs,
  lib,
  config,
  ...
}:
{
  programs.ssh = {
    enable = true;
    package = pkgs.openssh; # システムのがない場合に備えて一貫してインストール指定。
    enableDefaultConfig = false;
    settings = {
      ${
        lib.concatStringsSep " " [
          "bullet"
          "creep"
          "seminar"
          "ssd0086-wsl"
        ]
      } =
        {
          User = "ncaq";
        };
      "ssh.forgejo.ncaq.net" = {
        Port = 2222;
        User = "forgejo";
        # Forgejo's built-in SSH server doesn't support post-quantum key exchange.
        WarnWeakCrypto = "no-pq-kex";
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
    };
  };
  home.packages = with pkgs; [ mosh ];
}
