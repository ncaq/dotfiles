{
  lib,
  pkgs,
  config,
  ...
}:
{
  sops = {
    # `sops-install-secrets.service`を生成して、他のサービスから明示的に依存できるようにします。
    #
    # このユニットは`sysinit.target`より前に並び、
    # 構成の切り替えでも`sysinit-reactivation.target`によって通常のユニットより先に起動し直されます。
    # 既定の依存関係で`sysinit.target`の後に並ぶ通常のユニットは、
    # 秘密情報を読むために`after`を書く必要がありません。
    #
    # `requires`は、ユニットの文面に秘密情報のパスが現れないものにだけ書きます。
    # 理由は`test/nixos-boot/secret-dependents.nix`に書いています。
    # このユニットは秘密情報やその定義が変わるたびに切り替えで再起動され、
    # `requires`を書いたユニットも一緒に再起動されるので、それ以外には書きません。
    # 秘密情報が変わった時に起動し直すユニットは、秘密情報の`restartUnits`で指定します。
    useSystemdActivation = true;
    # 秘密鍵はgpg-vaultユーザに隔離されているので、そちらのGNUPGHOMEを参照します。
    # 復号はvaultのagentに委譲されるので、
    # agentをこのユニットより前に起動させる順序を`gpg-vault.nix`の`clientUnits`で付けています。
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
  # シークレットは使う各モジュールで宣言します。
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
}
