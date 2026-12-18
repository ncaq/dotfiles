{
  pkgs,
  lib,
  config,
  osConfig ? null,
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
      // lib.optionalAttrs
        (
          config.local.keyHolder.capabilities.authenticate
          && !lib.elem config.home.username (osConfig.services.gpg-vault.users or [ ])
        )
        {
          # systemdのuser unitが動かない環境では`SSH_AUTH_SOCK`が伝わらないので、
          # gpg-agentのソケットを直接指します。
          # gpg-vault環境ではソケットの場所が別で、
          # `SSH_AUTH_SOCK`も正しく伝わるため対象にしません。
          IdentityAgent = "${config.programs.gpg.homedir}/S.gpg-agent.ssh";
        };
    };
  };
  home.packages = with pkgs; [ mosh ];
}
