{
  lib,
  pkgs,
  config,
  osConfig ? null,
  ...
}:
let
  inherit (lib.hm.dag) entryBetween;
  inherit (config.programs.gpg) homedir;
  # このユーザのgpgとsshが、NixOSのgpg-vaultのagentへ向けられているか。
  # `users`に入っていても、gpg-vaultが無効なホストでは向けられていません。
  # `users`だけで判断すると、vaultの側の設定も単体向けの設定も入らずに、
  # どちらもgpgを設定しない状態になります。
  usesGpgVault =
    (osConfig.services.gpg-vault.enable or false)
    && lib.elem config.home.username osConfig.services.gpg-vault.users;
in
{
  config = lib.mkMerge [
    {
      # 共通部分の設定です。
      # NixOSではそちら側で設定の大半を行うので、
      # home-manager側では多くの設定は行いません。
      programs.gpg = {
        enable = true;
        publicKeys = [
          {
            trust = "ultimate";
            source = (import ../../key).publicKeyFile;
          }
          # Museの鍵は私自身の鍵です。
          # GnuPGを直接叩くかMuseエージェントを仲介するかの違いしかありません。
          # 原則的には`ultimate`にしても良いのですが、念の為`full`に留めておきます。
          {
            trust = "full";
            source = ../../key/muse-public-key.asc;
          }
        ];
        # 適用のたびに`trustdb.gpg`を宣言から作り直し、宣言していない信用を残しません。
        # 既定の`true`では信用を足すだけで消さないので、
        # 宣言から外したり下げたりした信用が端末に残り続けるためです。
        mutableTrust = false;
      };
      home = {
        # 空の`common.conf`を置いて`use-keyboxd`を有効にさせません。
        # この環境では公開鍵が少なく恩恵が薄い一方、
        # 非gracefulな終了で`pubring.db`のロックが残りうるので、
        # `keyboxd`は使わない。
        file."${homedir}/common.conf".text = "";
        # 最終復旧手段として秘密鍵を印刷するためのパッケージ。
        packages = [ pkgs.paperkey ];
      };
    }
    (lib.mkIf (!usesGpgVault) {
      # gpg-vaultを使わないユーザ向けの設定です。
      # NixOSでは、秘密鍵を持つホストはgpg-vaultを使います。
      # 秘密鍵を1つも持たないホストはgpg-vaultを動かさないので(`nixos/core/gpg-vault.nix`)、
      # NixOSでもこの設定を使います。
      # NixOS以外の一般のLinuxと、
      # Museの環境のUbuntuやNix-on-DroidなどTermux系統はこの設定を使います。
      # systemdのuser unitが動かない環境では、
      # シェルの初期化でagentが起動します。
      #
      # pinentryは使わず、パスフレーズが要る時はgpg自身に端末で入力させます。
      # 普段使う副鍵にはパスフレーズを付けておらず、
      # パスフレーズを入力するのは主鍵のUSBメモリを使う時のような手作業の時だけなので、
      # pinentryのGUIや端末のプログラムを入れる必要がありません。
      programs.gpg.settings.pinentry-mode = "loopback";
      services.gpg-agent = {
        enable = true;
        enableSshSupport = true;
        # 失効した鍵は`local.keyHolder.keys`が除いています。
        sshKeys = map (key: key.keygrip) (
          lib.filter (key: key.capabilities.authenticate) config.local.keyHolder.keys
        );
      };
      # home-managerの`sshAuthSock`モジュールが入れる`set-SSH_AUTH_SOCK.service`は、
      # 同じく`default.target`で起動する`emacs.service`などより前に並ばないので、
      # ユーザマネージャの起動時に読まれる`environment.d`でも伝えます。
      # systemdのuser unitが動かない環境では使われないだけです。
      systemd.user.sessionVariables.SSH_AUTH_SOCK = "$XDG_RUNTIME_DIR/gnupg/S.gpg-agent.ssh";
      # 非gracefulなシャットダウンで、
      # gpgがagentを自動起動する時に作るsentinel lockが残り、
      # `importGpgKeys`がagentに接続できなくなることがあるので消します。
      home.activation.cleanGpgStaleLocks = entryBetween [ "importGpgKeys" ] [ "createGpgHomedir" ] ''
        $DRY_RUN_CMD ${lib.getExe' pkgs.coreutils "rm"} -f "${homedir}/gnupg_spawn_agent_sentinel.lock"
      '';
    })
  ];
}
