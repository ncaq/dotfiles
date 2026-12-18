# masterのbulletの構成のクロージャを、seminarのストアにGC rootとして残します。
#
# bulletのクロージャはモデルのファイルを含んで300GiB近くあり、
# そのうち約190GiBはseminarの構成に含まれません。
# GCは毎朝それを消すので、
# その日の最初のCIはbulletのクロージャをniks3から取得し直して10分から20分ほど余計にかかり、
# 削除と取得と書き込みを毎日繰り返していました。
# https://github.com/ncaq/dotfiles/issues/1952
#
# rootにするのはデプロイ済みの構成ではなく、CIが見るmasterの構成です。
# masterのリビジョンが前回と同じ日は評価もビルドもせずに終わり、
# 変わった日も取得するのは既にストアにあるものを除いた差分だけです。
# flakeのinputはCIがniks3へ登録しているので、GitHubから取得するのはこのflake自身の先頭だけです。
#
# GCの前に動かしますが、GCのタイマーとは繋げません。
# 更新が見送られたり失敗したりしても古いrootは残るので、GCはそのまま動いてよく、
# 繋げるとその日のGCまで止まるためです。
# 更新の途中でGCと重なっても、
# 取得中のパスはNixの一時的なrootで守られるので消されません。
#
# # 権限
#
# 評価するのは自分のmasterなので信頼していて、
# masterに入った時点でどのみちホストへデプロイされます。
# それでも権限を絞るのは、多層防護と、
# 評価やスクリプトが誤動作した時にホストやネットワークを巻き込まないためです。
#
# rootではなく`DynamicUser`で動かします。
# `trusted-users`に入らないので、
# nix-daemonからはCIのランナと同じ信頼されないクライアントとして扱われ、
# ストアやnix-daemonの設定を変える権限を持ちません。
# GCのrootを`--out-link`で登録することは、信頼されなくてもできます。
#
# ファイルシステムは空の読み取り専用のtmpfsを`/`に被せて、
# 下の`serviceConfig`で挙げるものだけを見せます。
# ホストの`/etc`や`/var`は見えません。
# nixpkgsの`confinement`のchrootと同じ程度に絞りますが、
# 同じ定型のハードニングと並べて書けるように`TemporaryFileSystem`で隠します。
#
# 出口はインターネットだけに絞ります。
# 要るのはGitHubからの取得と名前解決だけで、
# キャッシュからの取得はnix-daemonが自分で行うので絞られません。
# 絞り方はNixのビルドと同じ`local.internetOnlyOutputRules`で、
# 本体の動的なユーザが出すパケットだけをoutputのフックでそこへ回します。
# 動的なユーザのUIDは起動のたびに変わるので、
# systemdの`NFTSet`で起動した時に集合へ入れさせて、止まった時に外させます。
# systemdは集合の操作の失敗を無視するので、
# 万一入らなかった時は絞られないまま動きます。
#
# 本体の実行中に`./install.sh`などでnftablesのルールが読み直された時も、
# 集合は作り直されて空になり、その回の残りは絞られないまま動きます。
# これは穴として受け入れています。
# 本体が動くのは朝の数分で、デプロイと重なることは稀で、
# 次の起動ではまた集合へ入るためです。
# 集合を使わずにユニットのcgroupのパスで一致させれば作り直しても残りますが、
# nftablesはルールを読み込む時点でそのcgroupが無いと読み込みごと失敗します。
# 本体は普段は止まっていてcgroupが無いので、起動の時にファイアウォール全体が読み込めなくなります。
#
# 抽象名前空間のUNIXドメインソケットへの接続は、nftablesでは止められません。
# 本体はホストのネットワーク名前空間で動き、nix-daemonへ繋ぐために`AF_UNIX`を使うので、
# `TemporaryFileSystem`や`PrivateIPC`でも隠せません。
# 今のseminarには、抽象名前空間で接続を待ち受けるサービスが無いことを前提にしています。
# そのようなサービスを足す時は、`ss -xl`の`@`で始まる行で確かめて、このサービスも見直します。
#
# 負荷の検査と再試行は、本体を起動する別のユニットに分けます。
# 理由はそのユニットの定義の前に書いています。
{
  config,
  lib,
  pkgs,
  hardening,
  ...
}:
let
  serviceName = "nix-gc-root-bullet";
  # 負荷を見てから本体を起動するユニット。
  startServiceName = "${serviceName}-when-idle";
  # 出口を絞るnftablesのテーブルと、本体の動的なユーザのUIDを入れる集合の名前。
  # systemdの`NFTSet`はハイフンを含む名前を受け付けずに、
  # ユニットを読む時に警告を出すだけで無視するので、アンダースコアで区切ります。
  egressTable = "nix_gc_root_bullet_egress";
  egressUsers = "users";
  # 稼働中のsystemdと同じパッケージの`systemctl`。
  systemctl = lib.getExe' config.systemd.package "systemctl";
  # `github:`の型で取るとGitHubのアーカイブが元になり、
  # Git LFSのファイルが実体ではなくポインタのまま入るので、
  # CIがビルドしたものとは別の構成になってキャッシュに当たりません。
  # gitの型で取って、`lfs=1`で実体にします。
  # flake.nixの`self.lfs`は、外からURLで参照された時には効きません。
  # 履歴は要らないので`shallow=1`で先頭だけを取ります。
  repository = "git+https://github.com/ncaq/dotfiles";
  fetchOptions = "shallow=1&lfs=1";
  attribute = "nixosConfigurations.bullet.config.system.build.toplevel";
  # ホストの`/etc`を見せないので、NixとgitがTLSの検証に使う証明書を直接渡します。
  caBundle = "${pkgs.cacert}/etc/ssl/certs/ca-bundle.crt";
  update = pkgs.writeShellApplication {
    name = serviceName;
    # Nixはgitの型のflakeを取得する時に`git`のコマンドを呼びます。
    runtimeInputs = [
      config.nix.package
      pkgs.git
      pkgs.jq
    ];
    text = ''
      state="$STATE_DIRECTORY"
      # ブランチの先頭は取得のキャッシュに残るので、`--refresh`で必ず問い合わせ直します。
      rev=$(nix flake metadata --refresh --json '${repository}?ref=master&${fetchOptions}' | jq -r .locked.rev)
      if [[ -f "$state/rev" && "$(< "$state/rev")" == "$rev" ]]; then
        echo "masterは前回と同じ$revなので、rootの更新は行いません"
        exit 0
      fi
      echo "master($rev)のbulletの構成をrootにします"
      # 評価の途中で要るものも、ローカルではビルドさせずにキャッシュから取らせます。
      toplevel=$(nix eval --max-jobs 0 --raw "${repository}?rev=$rev&${fetchOptions}#${attribute}.outPath")
      # derivationではなく出力のstoreパスを指定すると、Nixはビルドせずにキャッシュから取ります。
      # NixOSの構成のtoplevelや`etc`のような軽いderivationは`allowSubstitutes = false`で、
      # derivationを指定するとキャッシュにあってもローカルでビルドしようとしますが、
      # 出力のstoreパスならその指定に関わらず取れます。
      # masterが進んだ直後でCIがまだキャッシュへ登録していない時は、
      # 取れずに失敗して、古いrootのまま次の回に回します。
      nix build --out-link "$state/nixos-bullet" "$toplevel"
      printf '%s\n' "$rev" > "$state/rev"
    '';
  };
in
{
  systemd.services.${serviceName} = {
    description = "Keep the closure of bullet on master as a Nix GC root";
    wants = [ "network-online.target" ];
    after = [ "network-online.target" ];
    environment = {
      NIX_REMOTE = "daemon";
      # 取得と評価のキャッシュの書き先です。
      # `%C`はsystemdの指定子で、キャッシュのルートの`/var/cache`に展開されます。
      XDG_CACHE_HOME = "%C/${serviceName}";
      # `/etc/passwd`を見せないので、Nixは動的なユーザのホームを引けずに止まります。
      # 書き込めるCacheDirectoryをホームにします。
      HOME = "%C/${serviceName}";
      NIX_SSL_CERT_FILE = caBundle;
      GIT_SSL_CAINFO = caBundle;
      # Nixの評価器のGC(bdwgc)は、CPUの数を`/proc/stat`から数えます。
      # `ProcSubset = "pid"`で見せないので、
      # 警告を出して並列の回収を使わなくなります。
      # この変数があれば`/proc/stat`を読まずにその数を使います。
      GC_NPROCS = toString config.local.cpuThreads;
    };
    serviceConfig = hardening.network // {
      Type = "oneshot";
      ExecStart = lib.getExe update;
      DynamicUser = true;
      StateDirectory = serviceName;
      CacheDirectory = serviceName;
      TemporaryFileSystem = [ "/:ro" ];
      # `/`に被せたtmpfsが隠す`/proc`、`/sys`、`/dev`を名前空間の中に作り直します。
      MountAPIVFS = true;
      PrivateUsers = true;
      # tmpfsの上に見せるもの。
      BindReadOnlyPaths = [
        # 評価で読むflakeのソースは実行の途中でストアに入るので、
        # 実行ファイルのクロージャだけでは足りません。
        # ストアは元から誰でも読めるので、全体を見せても読めるものは増えません。
        "/nix/store"
        # ホストのnix-daemonへの接続。
        "/nix/var/nix/daemon-socket"
        # ホストと同じsubstituterの一覧と、flakeを使う設定を読ませます。
        # 信頼されないクライアントの一覧は、
        # nix-daemonが自分も持っているものだけに絞って使うので、同じものを送ります。
        # 秘密は`!include`で読むファイルに分けてあり、それは見せないので読まれません。
        "${config.environment.etc."nix/nix.conf".source}:/etc/nix/nix.conf"
        # systemd-resolvedのスタブへ問い合わせます。
        "/run/systemd/resolve/stub-resolv.conf:/etc/resolv.conf"
      ];
      # 書き込めるのは`StateDirectory`と`CacheDirectory`だけで、
      # 実行できるのはストアのものだけです。
      NoExecPaths = [ "/" ];
      ExecPaths = [ "/nix/store" ];
      # 他のプロセスと、プロセス以外の`/proc`の情報を見せません。
      ProtectProc = "invisible";
      ProcSubset = "pid";
      # systemd 261で入った圧力の監視は、
      # `/`をtmpfsで隠した名前空間を作る時にcgroupの`io.pressure`を探して失敗するので、
      # 有効にも無効にもせずに飛ばします。
      # このサービスは圧力を見ないので要りません。
      CPUPressureWatch = "skip";
      IOPressureWatch = "skip";
      MemoryPressureWatch = "skip";
      PrivateIPC = true;
      KeyringMode = "private";
      UMask = "0077";
      # 待ち受けはしません。
      SocketBindDeny = "any";
      # 出口を絞る集合へ、起動した時の動的なユーザのUIDを入れさせます。
      NFTSet = "user:inet:${egressTable}:${egressUsers}";
      SystemCallErrorNumber = "EPERM";
      # 普段は差分の取得だけで数分で終わります。
      # 初回やモデルの入れ替えの後は大きなファイルを取得するので余裕を持たせますが、
      # 毎日動くので、次の回に重なるほど長くは待ちません。
      # 途中で止められても古いrootは残ります。
      TimeoutStartSec = "4h";
      # 急ぐものではないので、同居するCIや公開サービスへリソースを譲ります。
      # 取得はnix-daemonが行うので、ここで下げられるのは評価だけです。
      Nice = 19;
      CPUSchedulingPolicy = "idle";
      IOSchedulingClass = "idle";
    };
  };

  # GCと同じように、負荷が高い時は始めずに時間を置いて確かめ直してから、本体を起動します。
  # 再試行の回数を確かめる`ExecCondition`はホストのsystemdに問い合わせるので、
  # `/`をtmpfsで隠した本体のユニットには置けません。
  # 先頭に`+`を付けたコマンドにも、tmpfsは掛かったまま`/proc`だけが作り直されず、
  # `systemctl`がchrootの中にいると判断して問い合わせないためです。
  systemd.services.${startServiceName} = {
    description = "Start ${serviceName}.service when the host is idle";
    serviceConfig =
      hardening.unixSocket
      // config.local.nixStoreMaintenance.retryServiceConfig
      // {
        Type = "oneshot";
        # 本体が終わるまで待って、その結果をこのユニットの結果にします。
        # 本体が失敗した時は、本体の失敗と同じく再試行しません。
        ExecStart = "${systemctl} start --wait ${serviceName}.service";
        # 時間の上限は本体の`TimeoutStartSec`だけにします。
        # このユニットの時間は負荷の検査から数え始めるので、
        # 同じ上限を掛けると本体より先に時間切れになりえて、
        # 待つのをやめるだけで本体は動き続け、結果が本体と食い違います。
        # 本体が時間切れになれば、`systemctl start --wait`も失敗で返ります。
        TimeoutStartSec = "infinity";
      };
  };

  systemd.timers.${startServiceName} = {
    wantedBy = [ "timers.target" ];
    timerConfig = {
      # GC(`pkgs/nix-store-maintenance/module.nix`の08:00)の1時間前に動かします。
      # 負荷で見送りが続くとGCより後になりますが、その日は古いrootがGCから守られるだけです。
      OnCalendar = "*-*-* 07:00:00 Asia/Tokyo";
      # seminarが止まっていて時刻を逃した回は、次の起動の時に動かします。
      Persistent = true;
    };
  };

  # 本体の動的なユーザが出すパケットだけを、インターネットへの出口に絞ります。
  networking.nftables.tables.${egressTable} = {
    family = "inet";
    content = ''
      ${config.local.privateNetworkSets}
      set ${egressUsers} {
        typeof meta skuid
      }

      chain output {
        type filter hook output priority filter; policy accept;
        meta skuid @${egressUsers} jump restrict
      }

      chain restrict {
        ${config.local.internetOnlyOutputRules}
      }
    '';
  };

  assertions = [
    {
      assertion = config.services.resolved.enable;
      message = "${serviceName}: 名前解決をsystemd-resolvedのスタブ宛だけ通しているので、systemd-resolvedが要ります";
    }
  ];
}
