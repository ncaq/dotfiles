/**
  GPG秘密鍵を通常ユーザから隔離するための専用ユーザとgpg-agentサービスのNixOSモジュール。
  仕組みと使い方は`README.md`に書いています。
*/
{
  lib,
  pkgs,
  config,
  hardening,
  ...
}:
let
  cfg = config.services.gpg-vault;
  # クライアント側(home-managerの`programs.gpg`)と同じ既定のgnupgに揃えるため、
  # `pkgs.gnupg`を直接参照せずNixOSの`programs.gnupg.package`を経由する。
  gnupg = config.programs.gnupg.package;

  vaultUser = "gpg-vault";
  stateDirectory = "gpg-vault";
  vaultHome = "/var/lib/${stateDirectory}";
  agentService = "gpg-vault-agent";

  # GNUPGHOMEに置く静的な設定のうち、どの鍵を使うかに依らないもの。
  gnupgHomeFiles = pkgs.gpg-vault;
  inherit (gnupgHomeFiles)
    clientSocketLinks
    publicSocketNames
    socketDir
    socketNames
    sshSocketName
    ;

  # gpgが標準で探す場所にある、`clientSocketLinks`のリンク。
  # gpg-agentがSSHのソケットを置く標準の場所でもあるので、`users`以外のユーザに向けても害はありません。
  clientSshSocket = "$XDG_RUNTIME_DIR/gnupg/${sshSocketName}";

  # gpgが標準で探す、dirmngrのソケットの場所。
  # `%t`はユーザのユニットでは`$XDG_RUNTIME_DIR`に展開されます。
  dirmngrSocket = "%t/gnupg/S.dirmngr";

  clientGpgConf = lib.concatLines [
    # ソケットが見つからない時にgpgが鍵を持たないagentを勝手にspawnすると、
    # 「秘密鍵が見つからない」という紛らわしいエラーになるため、
    # autostartを無効化してソケット不在を明示的なエラーにします。
    "no-autostart"
    # gpgは秘密鍵の一覧を一度に取る近道(`HAVEKEY --list`)を最初に試します。
    # 制限付きのソケットではagentがこれを必ず拒否するので、
    # 署名のたびに「problem with fast path key listing: Forbidden - ignored」が出ます。
    # 鍵ごとの問い合わせに切り替わるだけで動作に問題は無く、
    # この警告を止める条件は`quiet`しかありません。
    # 鍵ファイルの`Remote-list`が効くのは`KEYINFO --list`で、この警告には効きません。
    "quiet"
  ];

  # `trusted-key`で主鍵をultimate信頼として宣言します。
  # これによりpreStartでの`--import-ownertrust`によるgpg起動が不要になります。
  gpgConf = pkgs.writeText "gpg-vault-gpg.conf" ''
    trusted-key ${cfg.fingerprint}
  '';

  sshcontrolFile = pkgs.writeText "gpg-vault-sshcontrol" (lib.concatLines cfg.sshKeygrips);

  # v4のフィンガープリントとkeygripの形。どちらもSHA-1の160bitを、空白の無い大文字の16進数で書く。
  # 鍵の実在までは確かめられないが、空白入りの表記や鍵IDを渡す取り違えは評価の時に落とせる。
  hex40 = lib.types.strMatching "[0-9A-F]{40}";
in
{
  options.services.gpg-vault = {
    enable = lib.mkEnableOption "GPG秘密鍵を通常ユーザから隔離するgpg-agent";
    fingerprint = lib.mkOption {
      type = hex40;
      description = "ultimate信頼として宣言する主鍵のフィンガープリント。";
    };
    sshKeygrips = lib.mkOption {
      type = lib.types.listOf hex40;
      default = [ ];
      description = ''
        SSH認証に使用するGPGの鍵のkeygrip。
        副鍵を更新する間は新旧の両方を使えるように、複数を受け付ける。
      '';
    };
    publicKeyFile = lib.mkOption {
      type = lib.types.path;
      description = "vault側のpubringへ取り込む公開鍵のファイル。";
    };
    users = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ ];
      description = ''
        agentのソケットへ接続できるようにするユーザ。
        これらのユーザのgpgとsshは、標準の場所からagentのソケットへ繋ぐように設定する。
        このモジュールはユーザを作らないので、使う側で定義しておく。
      '';
    };
    clientUnits = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ ];
      example = [ "sops-install-secrets.service" ];
      description = ''
        agentへ接続するユニット。
        agentをこれらより前に起動して、これらの起動でagentも引き込む。
        失敗してもなるべく起動してほしいので弱い依存にする。
      '';
    };
    gnupgHome = lib.mkOption {
      type = lib.types.path;
      readOnly = true;
      default = "${vaultHome}/.gnupg";
      description = ''
        秘密鍵を持つgpg-vaultユーザのGNUPGHOME。
        rootで動くsops-install-secretsのように、vaultの鍵で復号するものが参照する。
      '';
    };
  };

  config = lib.mkIf cfg.enable {
    # 通常ユーザのgpgは`/run/user/<uid>/gnupg/`のソケットへ繋ぎます。
    # そこにあるのはagentのソケットへのリンクで、下のユーザのtmpfilesが置くので、
    # `user@<uid>.service`が動いていないと存在しません。
    # home-managerの有効化のようにログインの前に動くものからも繋げるように、
    # lingerでブートの時から`user@<uid>.service`を起動させておくことを求めます。
    assertions =
      map (user: {
        assertion = config.users.users.${user}.linger == true;
        message = "services.gpg-vault.usersの${user}には`users.users.${user}.linger = true`が必要です。";
      }) cfg.users
      ++ [
        {
          # `RuntimeDirectory`の名前は`socketDir`から`/run/`を外して作ります。
          # `lib.removePrefix`は接頭辞が無くても元の文字列を返すだけなので、
          # 外へ移すと評価は通ったまま、ユニットの起動の時に初めて失敗します。
          assertion = lib.hasPrefix "/run/" socketDir;
          message = "gpg-vaultのパッケージの`socketDir`(${socketDir})は`/run/`の下に置く必要があります。";
        }
      ];

    users = {
      users = {
        ${vaultUser} = {
          isSystemUser = true;
          group = vaultUser;
          home = vaultHome;
          description = "GPG secret key vault";
        };
      }
      # ソケットへの接続はgpg-vaultグループで制限します。
      // lib.genAttrs cfg.users (_: {
        extraGroups = [ vaultUser ];
      });
      groups.${vaultUser} = { };
    };

    environment = {
      etc = {
        # gpgは`~/.gnupg/gpg.conf`より先にこの全体の設定を読みます。
        # `[user 名前]`から次の`[user]`までの行は、そのユーザのgpgにだけ効きます。
        # 秘密鍵を管理するgpg-vaultユーザや、rootで動くsops-install-secretsのgpgには効かせません。
        "gnupg/gpg.conf".text = lib.concatMapStrings (user: ''
          [user ${user}]
          ${clientGpgConf}'') cfg.users;
        # `emacs.service`のようなsystemdのユーザサービス向けです。
        # ユーザマネージャが起動の時に読み、`$XDG_RUNTIME_DIR`はそこで展開されます。
        "environment.d/60-gpg-vault.conf".text = ''
          SSH_AUTH_SOCK=${clientSshSocket}
        '';
      };
      # シェル向けです。
      # ユーザマネージャの環境はログインシェルへ引き継がれません。
      extraInit = ''
        if [ -n "$XDG_RUNTIME_DIR" ]; then
          export SSH_AUTH_SOCK="${clientSshSocket}"
        fi
      '';
    };

    systemd = {
      # gpgとsshは標準のソケットの場所(`$XDG_RUNTIME_DIR/gnupg/`)を参照するため、
      # symlinkでvault agentのソケットへ誘導します。
      # `%t`はユーザのtmpfilesでは`$XDG_RUNTIME_DIR`に展開されます。
      user.tmpfiles.users = lib.genAttrs cfg.users (_: {
        rules = [
          "d %t/gnupg 0700 - -"
        ]
        ++ lib.mapAttrsToList (
          name: target: "L+ %t/gnupg/${name} - - - - ${socketDir}/${target}"
        ) clientSocketLinks;
      });

      # 鍵サーバやWKDから公開鍵を取ってくるdirmngrを、ユーザのsystemdがソケットへの接続で起動します。
      # gpgは普段dirmngrを自分で起動しますが、
      # 上の`no-autostart`はagentとdirmngrを区別せずに止めるので、
      # 何もしないと`gpg --locate-keys`などが「dirmngrがありません」で失敗します。
      # dirmngrは秘密鍵を扱わないので、vaultの側ではなく通常ユーザ自身の権限と`~/.gnupg`で動かします。
      #
      # NixOSの`programs.gnupg.dirmngr.enable`も同じユニットを作りますが、
      # ユーザごとのgpg-agentを起動する`programs.gnupg.agent.enable`が前提なので使えません。
      #
      # ユーザのユニットは全てのユーザに入ります。
      # `users`以外のユーザのgpgは自分でdirmngrを起動できますが、
      # 同じ場所のソケットから起動されるだけなので害はありません。
      user.sockets.dirmngr = {
        description = "GnuPG network certificate management daemon";
        wantedBy = [ "sockets.target" ];
        socketConfig = {
          ListenStream = dirmngrSocket;
          SocketMode = "0600";
          DirectoryMode = "0700";
        };
      };
      user.services.dirmngr = {
        description = "GnuPG network certificate management daemon";
        requires = [ "dirmngr.socket" ];
        serviceConfig.ExecStart = "${lib.getExe' gnupg "dirmngr"} --supervised";
      };

      tmpfiles.settings."50-gpg-vault" =
        let
          vaultDir = {
            user = vaultUser;
            group = vaultUser;
            mode = "0700";
          };
        in
        {
          # ディレクトリは実体として作ります。
          ${vaultHome}.d = vaultDir;
          ${cfg.gnupgHome}.d = vaultDir;
          "${cfg.gnupgHome}/private-keys-v1.d".d = vaultDir;
          # 空のファイルを実体として作ります。
          # 空にするのはkeyboxdを有効化しないためです。
          # 有効化するとkeyboxdデーモンが`pubring.db`のロックを抱え続けるため、
          # rootで動くsops-install-secretsがこのGNUPGHOMEを参照する際に、
          # ロック競合で復号化に失敗します。
          "${cfg.gnupgHome}/common.conf".f = {
            user = vaultUser;
            group = vaultUser;
            mode = "0600";
          };
          # 内容を持つ設定ファイルはstoreへのsymlinkにします。
          "${cfg.gnupgHome}/gpg.conf"."L+".argument = "${gpgConf}";
          "${cfg.gnupgHome}/sshcontrol"."L+".argument = "${sshcontrolFile}";
        }
        // lib.genAttrs' ([ "gpg-agent.conf" ] ++ socketNames) (
          name:
          lib.nameValuePair "${cfg.gnupgHome}/${name}" {
            "L+".argument = "${gnupgHomeFiles}/${name}";
          }
        );

      services.${agentService} = {
        description = "gpg-agent holding secret keys isolated from normal users";
        # sops-install-secretsは`sysinit.target`より前に走り、
        # このサービスの後に順序付けされています。
        # 既定の依存関係(`After=basic.target`など)が残っていると、
        # 順序が循環してsystemdがsops-install-secretsのジョブを削除してしまい、
        # シークレットが展開されなくなります。
        unitConfig.DefaultDependencies = false;
        wantedBy = [
          # 既定の依存関係を外した代わりにsysinit段階で起動します。
          # 接続するユニットからの引き込みに頼らず自身も`sysinit.target`から引き込みます。
          "sysinit.target"
        ]
        # agentが未起動だとgpgのautostartがリダイレクト先の、
        # 存在しない`socketDir`にソケットを作ろうとして失敗します。
        ++ cfg.clientUnits;
        after = [
          "local-fs.target"
          # GNUPGHOMEの設定ファイルはtmpfilesで配置されるためその後に起動します。
          "systemd-tmpfiles-setup.service"
          # 秘密鍵を扱うプロセスなので、
          # 保存済みエントロピーの投入を待ちます。
          "systemd-random-seed.service"
          # 同じ理由で、
          # sysctlによるカーネル側の保護の適用も待ちます。
          "systemd-sysctl.service"
        ];
        before = [
          # ユーザセッションがソケットを参照する前に起動を完了させます。
          "sysinit.target"
          # 既定の依存関係を外すと停止時の`shutdown.target`との衝突と順序も失われるため、
          # シャットダウン時に確実に停止するよう下の`conflicts`と合わせて明示的に復元します。
          "shutdown.target"
        ]
        ++ cfg.clientUnits;
        conflicts = [ "shutdown.target" ];
        # agentが読む設定はtmpfilesで配置されていてunit定義に含まれないため、
        # 内容が変わってもそのままではサービスが再起動されません。
        # 設定変更時に確実に再起動させます。
        restartTriggers = [
          gnupgHomeFiles
          sshcontrolFile
        ];
        # rootで動くsops-install-secretsがこのGNUPGHOMEで復号する際に、
        # 鍵IDを解決できるよう公開鍵をvault側のpubringにも取り込みます。
        # GNUPGHOMEの中で宣言的に置けないのはこれだけで、
        # importは冪等なのでpreStartで毎回行います。
        # ExecStartPreは`User=`で指定したgpg-vaultユーザで実行されます。
        preStart = ''
          umask 077
          ${lib.getExe' gnupg "gpg"} --batch --no-autostart --quiet --import ${cfg.publicKeyFile}
        '';
        serviceConfig =
          # 秘密鍵を扱うプロセスなので、
          # 不要な場所を見せず不要な特権と通信経路を断ちます。
          # gpg-agentのソケットはUNIXドメインのみでネットワーク通信は不要です。
          hardening.unixSocket // {
            User = vaultUser;
            Group = vaultUser;
            # gpg-agentはソケットを作り終えてからforkするため、
            # forkingなら起動完了時点でソケットが利用可能です。
            Type = "forking";
            ExecStart = "${lib.getExe' gnupg "gpg-agent"} --daemon";
            # gpg-agentはumaskに関係なくソケットを0700で生成することを検証済みなので、
            # このchmodによるグループ書き込み(=接続)許可は必須です。
            # ExecStartPostの完了までunitはstartedにならないため、
            # After=で順序付けされた依存サービスが0700の窓に当たることはありません。
            # 全てのコマンドを受け付けるソケットは対象に入れず、0700のまま残します。
            ExecStartPost = lib.escapeShellArgs (
              [
                (lib.getExe' pkgs.coreutils "chmod")
                "0660"
              ]
              ++ map (name: "${socketDir}/${name}") publicSocketNames
            );
            Restart = "on-failure";
            Environment = [ "GNUPGHOME=${cfg.gnupgHome}" ];
            UMask = "0007";
            # `socketDir`の実体です。
            # パッケージのリダイレクト先とずれないように、名前は`socketDir`から取ります。
            RuntimeDirectory = lib.removePrefix "/run/" socketDir;
            RuntimeDirectoryMode = "0750";
            # `vaultHome`の実体です。
            StateDirectory = stateDirectory;
            StateDirectoryMode = "0700";
          };
      };
    };
  };
}
