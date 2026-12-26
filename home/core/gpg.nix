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
          # GitHubがWeb上のマージや編集で作るコミットに署名する鍵です。
          # 取り込んでおくと、そのコミットの署名を検証できます。
          # `trust`は付けません。
          # `trust`は「その鍵が証明した他の鍵」を有効と見なすかの設定で、鍵自体が有効な時にだけ効きます。
          # 自分の主鍵で証明していないこの鍵は有効ではないので、`full`以下を付けても何も変わりません。
          # `ultimate`は鍵自体を有効にしますが、GitHubが証明した他の鍵まで有効になります。
          # 鍵を取り違えていないことは、リポジトリに同梱したファイルのフィンガープリントで担保します(`key/README.md`)。
          { source = ../../key/github-web-flow-public-key.asc; }
        ];
        # 適用のたびに`trustdb.gpg`を宣言から作り直し、宣言していない信用を残しません。
        # 既定の`true`では信用を足すだけで消さないので、
        # 宣言から外したり下げたりした信用が端末に残り続けるためです。
        mutableTrust = false;
        # 宣言していない鍵は、必要になった時に`gpg --locate-keys <メールアドレス>`や
        # `gpg --recv-keys <フィンガープリント>`で取り込みます。
        # 取り込んだ鍵に信用は付かず、鍵束に残るだけです。
        #
        # `auto-key-retrieve`は有効にしません。
        # 署名を検証するたびに署名者のフィンガープリントを外部のサーバへ送り、
        # 宣言していない鍵が鍵束に溜まり続けるためです。
        #
        # メールアドレスから鍵を探す時に、既定の手元の鍵束とWKDに加えて鍵サーバも引きます。
        settings.auto-key-locate = "local,wkd,keyserver";
        # keys.openpgp.orgは、持ち主がメールアドレスを確認した鍵しかアドレスで引けないので、
        # 他人が勝手に登録した鍵を掴まされにくい鍵サーバです。
        #
        # ポートを明示して、dirmngrにSRVレコード(`_pgpkey-https._tcp`)を引かせません。
        # keys.openpgp.orgはSRVレコードを持たず、引く必要がありません。
        # 一方でsystemd-resolvedがこの問い合わせに失敗を返すことがあり、
        # dirmngrはそれを「レコードが無い」とは扱わずに鍵の取得ごと失敗させます。
        dirmngrSettings.keyserver = "hkps://keys.openpgp.org:443";
      };
      home = {
        # 空の`common.conf`を置いて`use-keyboxd`を有効にさせません。
        # この環境では公開鍵が少なく恩恵が薄い一方、
        # 非gracefulな終了で`pubring.db`のロックが残りうるので、
        # `keyboxd`は使わない。
        file."${homedir}/common.conf".text = "";
        # 起動済みのdirmngrは`dirmngr.conf`が変わっても読み直しません。
        # lingerのユーザではログアウトしても終了しないので、変わった時に読み直させます。
        # systemdのユニットの再起動にしないのは、gpgが自分でdirmngrを起動する環境でも効かせるためです。
        file."${homedir}/dirmngr.conf".onChange = ''
          ${lib.getExe' config.programs.gpg.package "gpgconf"} --reload dirmngr
        '';
        # 最終復旧手段として秘密鍵を印刷するためのパッケージ。
        packages = [ pkgs.paperkey ];
      };
    }
    (lib.mkIf (!usesGpgVault) {
      # gpg-vaultを使わないユーザ向けの設定です。
      # NixOSでも、秘密鍵を1つも持たずgpg-vaultを動かさないホストはこの設定を使います。
      # NixOS以外の一般のLinuxと、
      # Museの環境のUbuntuやNix-on-DroidなどTermux系統もこの設定を使います。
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
