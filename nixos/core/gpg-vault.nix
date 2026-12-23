{
  lib,
  config,
  username,
  ...
}:
{
  imports = [ ../../pkgs/gpg-vault/module.nix ];

  services.gpg-vault = {
    # 秘密鍵を1つも持たないホストには、隔離するものが無いので動かさない。
    # home-managerの側(`home/core/gpg.nix`)は、vaultを使わないユーザとして扱う。
    enable = config.local.keyHolder.keys != [ ];
    inherit (import ../../key) fingerprint publicKeyFile;
    # このホストが持っている鍵のうち、認証の能力のあるものをSSH認証に使う(`key/holder-module.nix`)。
    sshKeygrips = map (key: key.keygrip) (
      lib.filter (key: key.capabilities.authenticate) config.local.keyHolder.keys
    );
    users = [ username ];
    clientUnits = [
      # home-managerの有効化の`importGpgKeys`などはgpg-agentに接続する。
      "home-manager-${username}.service"
    ]
    # sops-nixはvaultのagent経由で復号する。
    # シークレットが1つも無いとsops-nixはこのユニットを作らないので、
    # 存在しないユニットへ依存を張らないように、その時は入れない。
    ++ lib.optional (config.sops.secrets != { }) "sops-install-secrets.service";
  };
}
