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
  # NixOSでは秘密鍵を`nixos/core/gpg-vault.nix`のgpg-vaultユーザのagentが持ちます。
  # コーディングエージェントなどによる秘密鍵ファイルのうっかり流出を防ぐためです。
  # gpgとsshをそのagentへ向ける設定もNixOSの側が置くので、
  # ここでは自分のgpg-agentを起動しないことだけを決めます。
  useVault = lib.elem config.home.username (osConfig.services.gpg-vault.users or [ ]);
in
{
  config = lib.mkMerge [
    {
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
      # 空の`common.conf`を置いて`use-keyboxd`を有効にさせません。
      # 有効だとkeyboxdが`pubring.db`のロックを抱え続け、
      # rootで動く`sops-install-secrets`がユーザのkeyringを読めずに復号に失敗します。
      # keyboxdの設定は`gpg.conf`ではなく`common.conf`から読まれます。
      home.file."${homedir}/common.conf".text = "";
      # 最終復旧手段として秘密鍵を印刷するためのパッケージ。
      home.packages = [ pkgs.paperkey ];
    }
    (lib.mkIf (!useVault) {
      # pinentryは使わず、パスフレーズが要る時はgpg自身に端末で入力させます。
      # 普段使う副鍵にはパスフレーズを付けておらず、
      # パスフレーズを入力するのは主鍵のUSBメモリを使う時のような手作業の時だけなので、
      # pinentryのGUIや端末のプログラムを入れる必要がありません。
      # gpg-vaultを使う環境では制限付きのソケットが`loopback`への切り替えを拒否するので設定しません。
      programs.gpg.settings.pinentry-mode = "loopback";
      # Termuxでもこの設定を使います。
      # systemdのユニットは使われず、シェルの初期化でagentが起動します。
      services.gpg-agent = {
        enable = true;
        enableSshSupport = true;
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
