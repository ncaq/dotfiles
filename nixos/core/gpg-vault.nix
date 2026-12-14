{
  lib,
  config,
  username,
  ...
}:
{
  # GPG秘密鍵を通常ユーザから隔離する仕組みの本体は、パッケージの隣にある。
  # GNUPGHOMEの設定とユニットの権限が対になっていて、パッケージのテストもそのユニットを動かすため。
  imports = [ ../../pkgs/gpg-vault/module.nix ];

  services.gpg-vault = {
    enable = true;
    inherit (import ../../key) fingerprint publicKeyFile;
    # このホストが持っている鍵のうち、認証の能力のあるものをSSH認証に使う(`key/holder-module.nix`)。
    sshKeygrips = map (key: key.keygrip) (
      lib.filter (key: key.capabilities.authenticate) config.local.keyHolder.keys
    );
    users = [ username ];
    clientUnits = [
      # home-manager activationのimportGpgKeysなどはgpg-agentに接続します。
      "home-manager-${username}.service"
      # vaultのagent経由で復号します。
      "sops-install-secrets.service"
    ];
  };
}
