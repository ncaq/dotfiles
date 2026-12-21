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
      # home-manager activationのimportGpgKeysなどはgpg-agentに接続します。
      "home-manager-${username}.service"
    ]
    # vaultのagent経由で復号します。
    # sops-nixはシークレットが1つも無いとこのユニットを作らないので、
    # 存在しないユニットへ依存を張らないように、その時は入れません。
    # 暗号鍵を持たないホストはシークレットを宣言しないので、そうなります(`sops.nix`)。
    ++ lib.optional (config.sops.secrets != { }) "sops-install-secrets.service";
  };
}
