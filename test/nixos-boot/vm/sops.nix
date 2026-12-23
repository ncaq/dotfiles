# テストVMには秘密鍵を渡さないので、秘密情報を復号しなくても構成を組み立てられるようにします。
#
# `sops-install-secrets.service`と、秘密情報が無いと起動できないユニットは、
# `../secret-dependents.nix`が実機の構成から集めて、`../default.nix`が無効化します。
{ lib, ... }:
{
  sops = {
    validateSopsFiles = false;
    gnupg = {
      home = lib.mkForce "/run/sops-dummy";
      sshKeyPaths = lib.mkForce [ ];
    };
  };
}
