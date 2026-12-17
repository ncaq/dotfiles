{
  lib,
  pkgs,
  config,
  isClient,
  osConfig ? null,
  ...
}:
let
  inherit (lib.hm.dag) entryBetween;
  inherit (config.programs.gpg) homedir;
  # NixOSでは秘密鍵を`nixos/core/gpg-vault.nix`のgpg-vaultユーザのagentが持ち、
  # 自分ではgpg-agentを起動せずソケットだけをそちらへ向けます。
  # コーディングエージェントなどによる秘密鍵ファイルのうっかり流出を防ぐためです。
  useVault = osConfig != null;
in
{
  imports = [ ../../pkgs/gpg-vault/home-module.nix ];

  config = lib.mkMerge [
    {
      programs.gpg = {
        enable = true;
        publicKeys = [
          {
            trust = "ultimate";
            source = (import ../../key).publicKeyFile;
          }
          # Museの鍵の有効性は上の主鍵による証明で決まるので、所有者信用は与えません。
          # 与えるとMuseの主鍵が証明した他の鍵まで有効になってしまうためです。
          { source = ../../key/muse-public-key.asc; }
        ];
      };
      # 空の`common.conf`を置いて`use-keyboxd`を有効にさせません。
      # 有効だとkeyboxdが`pubring.db`のロックを抱え続け、
      # rootで動く`sops-install-secrets`がユーザのkeyringを読めずに復号に失敗します。
      # keyboxdの設定は`gpg.conf`ではなく`common.conf`から読まれます。
      home.file."${homedir}/common.conf".text = "";
      # 最終復旧手段として秘密鍵を印刷するためのパッケージ。
      home.packages = [ pkgs.paperkey ];
      services.gpg-vault.enable = useVault;
    }
    (lib.mkIf (!useVault) {
      # Termuxでもこの設定を使います。
      # systemdのユニットは使われず、シェルの初期化でagentが起動します。
      services.gpg-agent = {
        enable = true;
        enableSshSupport = true;
        # `pinentry-gnome3`はモーダルでウィンドウを固定してパスワードマネージャが使いづらいので、
        # クライアントPCでは`pinentry-qt`を使います。
        # それ以外ではQtを引き連れないように`pinentry-curses`にします。
        pinentry.package = if isClient then pkgs.pinentry-qt else pkgs.pinentry-curses;
        # 失効した鍵は`local.keyHolder.keys`が除いています。
        sshKeys = map (key: key.keygrip) (
          lib.filter (key: key.capabilities.authenticate) config.local.keyHolder.keys
        );
      };
      # `enableSshSupport`が有効にする`set-SSH_AUTH_SOCK.service`は、
      # 同じく`default.target`で起動する`emacs.service`などより前に並ばないので、
      # ユーザマネージャの起動時に読まれる`environment.d`でも伝えます。
      systemd.user.sessionVariables.SSH_AUTH_SOCK = "$XDG_RUNTIME_DIR/gnupg/S.gpg-agent.ssh";
      # WSLの終了などの非gracefulなシャットダウンで、
      # gpgがagentを自動起動する時に作るsentinel lockが残り、
      # `importGpgKeys`がagentに接続できなくなることがあるので消します。
      home.activation.cleanGpgStaleLocks = entryBetween [ "importGpgKeys" ] [ "createGpgHomedir" ] ''
        $DRY_RUN_CMD ${lib.getExe' pkgs.coreutils "rm"} -f "${homedir}/gnupg_spawn_agent_sentinel.lock"
      '';
    })
  ];
}
