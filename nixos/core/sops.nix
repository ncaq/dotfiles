{
  lib,
  pkgs,
  config,
  ...
}:
{
  sops = {
    # sops-install-secrets.serviceを生成し、他のサービスから明示的に依存可能にする。
    useSystemdActivation = true;
    # gnupgの設定を明示的に指定します。
    # 秘密鍵はgpg-vaultユーザに隔離されているため(gpg-vault.nix)、
    # そちらのGNUPGHOMEを参照します。
    # 復号はvault agentにソケット経由で委譲されるため、
    # gpg-vault.nixの`clientUnits`に`sops-install-secrets.service`を入れています。
    # それを受けて`pkgs/gpg-vault/module.nix`が、agentをこのユニットより前に起動します。
    gnupg = {
      home = config.services.gpg-vault.gnupgHome;
      sshKeyPaths = [ ];
    };
  };

  environment.systemPackages = [ pkgs.sops ];

  # 暗号鍵を持たないホストでシークレットを宣言すると、
  # 評価とビルドは通るのに`sops-install-secrets.service`が復号に失敗して、
  # 構成の切り替えが失敗で終わり、シークレットを読むユニットも起動できなくなります。
  # シークレットを足す時に`capabilities.encrypt`の条件を書き忘れても評価で気付けるようにします。
  #
  # 条件で囲むのは、どのホストでも読み込まれうる層のモジュールだけです。
  # `nixos/host/`の下のホストに固有のモジュールは、
  # そのホストが暗号鍵を持っていると決まっているので囲んでいません。
  # ホストが暗号鍵を持たなくなった時は、このassertionが挙げるシークレットを見て整理してください。
  assertions = [
    {
      assertion = config.sops.secrets == { } || config.local.keyHolder.capabilities.encrypt;
      message = ''
        暗号鍵を持たないホストでsops-nixのシークレットが宣言されています: ${lib.concatStringsSep ", " (lib.attrNames config.sops.secrets)}
        シークレットの宣言と、それを参照する宣言を`lib.mkIf config.local.keyHolder.capabilities.encrypt`で囲んでください。
      '';
    }
  ];

  # 個別のシークレットは使用する各モジュールで定義します。
  # 層のモジュールでは、上の通りシークレットとそれを参照する宣言を条件で囲みます。
  # 例:
  # lib.mkIf config.local.keyHolder.capabilities.encrypt {
  #   sops.secrets."something/api-token" = {
  #     sopsFile = ../../../secrets/something.yaml;
  #     key = "api_token";
  #   };
  #   services.something.tokenFile = config.sops.secrets."something/api-token".path;
  # }
}
