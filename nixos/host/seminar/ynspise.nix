/**
  Muse向けの作業環境のynspiseを、NixOS Containerとして動かします。

  ynspiseは`flake.nix`の`hostInfo`に載った独立したホストで、
  中の構成は`nixos/host/ynspise.nix`にあります。
  何のための環境かと、seminarとの分担は`nixos/host/ynspise/README.md`に書いています。
  ここにはコンテナの外枠だけを書きます。

  # 最初のシステム

  プロファイルが無い時だけ、このホストの構成と同じコミットのynspiseの構成を最初の世代にします。
  seminarの構成がそのクロージャを含むので、
  seminarをビルドできていれば、最初の起動に評価もビルドもネットワークも要りません。

  引き換えに、seminarの構成の評価がynspiseの構成の評価を含みます。
  同じ評価の結果を使って、
  残すディレクトリを中の構成の宣言から導き、
  外枠と中の構成が食い違っていないことも確かめます。
  ブートテストのVMでも実機と同じynspiseが起動します。

  # スナップショット

  残すディレクトリは全て1つのサブボリュームの下に置いて、
  snapperで他のホストのrootと同じように定期的にスナップショットを取ります。
  中で動くエージェントが自分で消したファイルを、自分で探して取り戻せるようにするためです。
  MuseのVMのホームもここへ流し込まれるので(`home/muse/home-backup.nix`)、
  そのバックアップの履歴にもなります。

  スナップショットは`snapshots-to-noa.nix`でnoaへ転送して、
  中からは転送した後のnoaのものだけを`/.snapshots`で読み取り専用で見せます。
  SSDの上に一度スナップショットを作るのは、
  btrfsのsendが同じファイルシステムの読み取り専用のスナップショットを元にするからです。
  スナップショットのnoaへの転送とbind mountのために、
  noaがマウントされていないとこのコンテナは起動しません。
*/
{
  lib,
  pkgs,
  config,
  inputs,
  hardening,
  ...
}:
let
  name = "ynspise";
  lan = config.local.lan.ipv4Subnet;
  # 中の`/etc/hosts`でホスト上のCaddyへ向ける名前。`caddy.nix`が決めています。
  caddyHosts = config.local.caddyMachineHosts.${name};
  guest = inputs.self.nixosConfigurations.${name}.config;
  # nixpkgsのコンテナのモジュールが、`flake`を書いたコンテナを起動するプロファイルのディレクトリ。
  profileDirectory = "/nix/var/nix/profiles/per-container/${name}";
  # 残すディレクトリを置く、ホスト側のディレクトリ。
  persistRoot = "/var/lib/${name}";
  # snapperでスナップショットを取るサブボリューム。
  # 残すディレクトリは全てこの下に、コンテナの中と同じパスで置く。
  # `persistRoot`そのものにしないのは、
  # `persistRoot`は下の`fileSystems`のマウントポイントで、
  # systemdがマウントの前に普通のディレクトリとして作ってしまうから。
  # マウントの後に動くtmpfilesなら、この下にサブボリュームを作れる。
  stateRoot = "${persistRoot}/state";
  hostPathOf = guestPath: "${stateRoot}${guestPath}";
  # 中のユーザとグループの名前から数値のIDを引く。
  # idmapで渡すので、ホストでも同じ数値のIDを所有者にすれば、中からその名前の所有に見える。
  # ホストに同じ名前のユーザが居るとは限らないので、名前ではなく数値で書く。
  idOf =
    kind: id:
    if id == null then throw "${name}: 残すディレクトリの所有者の${kind}は、IDを宣言で固定したものにしてください" else toString id;
  uidOf = user: idOf "ユーザ`${user}`" guest.users.users.${user}.uid;
  gidOf = group: idOf "グループ`${group}`" guest.users.groups.${group}.gid;
  seedProfile = pkgs.writeShellApplication {
    name = "${name}-profile-seed";
    runtimeInputs = [ pkgs.coreutils ];
    # `nix-env --profile <プロファイル> --set <パス>`が作るのと同じ形のリンクを置きます。
    # `nix-env`を使わないのは、ブートテストのVMにはNixのデータベースが無く、
    # ストアを開けないからです(`test/nixos-boot/vm/container.nix`)。
    # プロファイルの下のリンクなので、指した先はGCのルートになります。
    text = ''
      mkdir -p ${lib.escapeShellArg profileDirectory}
      ln -sfn ${guest.system.build.toplevel} ${lib.escapeShellArg "${profileDirectory}/system-1-link"}
      ln -sfn system-1-link ${lib.escapeShellArg "${profileDirectory}/system"}
    '';
  };
in
{
  containers.${name} = {
    # 中のシステムを`profileDirectory`のプロファイルから起動させるために書きます。
    # 値そのものは使いません。
    # nixpkgsはプロファイルが無い時に`nixos-container update`でこのflakeをビルドしますが、
    # `nixos-container`は設定ファイルから読んだflakeの属性名を`container`に決め打ちするので失敗します。
    # 成功したとしても、コンテナのユニットの中で、
    # 起動の制限時間の内に、GitHubから取得した構成を評価することになります。
    # プロファイルは下の`ynspise-profile-seed.service`が先に置くので、その経路は通りません。
    flake = "github:ncaq/dotfiles#${name}";
    # 中のsystemdが起動を終えるまでが制限時間に入り、
    # home-managerの有効化もそこに含まれます。
    # ホームディレクトリが空の初回は数分かかるので、既定の1分では足りません。
    timeoutStartSec = "15min";
    # 設定の適用では再起動しません。
    # 中のシステムはこのホストの構成に入っていませんが、
    # ホスト側のユニットはsystemdやnixpkgsの起動スクリプトのパスを含むので、
    # nixpkgsの更新でも外枠の変更でも変更扱いになります。
    # 既定ではそのたびに再起動されて、中で動いている作業とsshのセッションが全て殺されます。
    # 外枠の変更は、中で何も動いていない時に手で`container@ynspise`を再起動すると反映されます。
    restartIfChanged = false;
    # `/etc/localtime`を中のシステムに任せます。
    # nspawnは既定で、ホストの`/etc/localtime`の指す先を読み取り専用でbind mountします。
    # 他のコンテナは中から構成を切り替えないので困りませんが、
    # ynspiseは中で`nixos-rebuild switch`するたびに、
    # `/etc`の更新が`/etc/localtime`を置き換えられずに警告を出します。
    # タイムゾーンは中の構成が`time.timeZone`で持っています。
    extraFlags = [ "--timezone=off" ];
    local.guestConfig = guest;
    # 中の側の設定は`nixos/host/ynspise/postgresql.nix`にあります。
    local.postgres = true;
    local.idmapBindMounts =
      lib.mapAttrs (guestPath: _: {
        hostPath = hostPathOf guestPath;
        isReadOnly = false;
      }) guest.local.guestPersist
      // {
        # noaへ転送したスナップショット。
        # rootのsnapperのconfigと同じ場所と形になります。
        # SSDの上のスナップショットは見せません。
        # 見せても困りませんが、同じものが2箇所に見えて分かりにくい割に得るものが少ないからです。
        # idmapで渡すので、中のrootからはホストと同じくrootの所有に見えて、中のrootだけが読めます。
        "/.snapshots".hostPath = config.local.snapshotsToNoa.${name}.targetSnapshots;
      };
  };

  # 中のエージェントがうっかり暴走させても、
  # 同じPostgreSQLを使う他のサービスを巻き込みにくくする簡易の柵です。
  # 悪意を止めるものではなく、`statement_timeout`は中から`SET`で変えられます。
  # データベースの大きさの上限はPostgreSQLに無いので付けていません。
  postgresLimit.${name} = {
    # 全体の上限は既定の100で、他のサービスが普段使うのは合わせて30から40ほどです。
    # 使い切っても、他のサービスが繋がらなくなることはない数にします。
    # `mackerel.nix`の接続数のチェックはPostgreSQL自身の背景プロセスも数えるので、
    # 使い切ると警告は出ることがあります。
    connection = 30;
    setting = {
      # 終わらないクエリがCPUとディスクを使い続けないようにします。
      statement_timeout = "10min";
      # 巨大な並べ替えや結合の一時ファイルでディスクを埋めにくくします。
      # superuserでなければ変えられません。
      # プロセスごとの上限で、並列クエリのワーカにも別に掛かるので、合計の量は抑えられません。
      temp_file_limit = "10GB";
    };
  };

  # 中のシステムが起動していなくても取れるように、ホストのsnapperで取ります。
  # 取る頻度は他のホストのrootと同じ既定のままにします。
  # MuseのVMのホームの流し込みとは時刻を合わせません。
  # 流し込みの最中に取った中途半端なものがあっても、
  # 前後のどれかは流し込みを終えた状態になっています。
  services.snapper.configs.${name} = {
    SUBVOLUME = stateRoot;
    TIMELINE_CREATE = true;
    TIMELINE_CLEANUP = true;
    # rootの設定(`nixos/kernel/snapper.nix`)と同じ値にします。
    FREE_LIMIT = "0.2";
  };

  local.snapshotsToNoa.${name} = {
    # 転送元のSSDには、転送までの間と増分転送の元になる分だけを残します。
    # 古い世代はnoaに任せるので、monthlyとyearlyは残しません。
    sourceLimit = {
      hourly = 24;
      daily = 7;
      monthly = 0;
      yearly = 0;
    };
    # rootの転送先(`root-snapshots-to-noa.nix`)より下限も上限も多くします。
    # 中の内容はエージェントが自動で書き換えたものが多く、
    # 消してしまったことに後から気付くまでの期間も長くなりがちだからです。
    # 下限が多いので、noaの空き容量が逼迫した時は、
    # 他のconfigの古い世代の方が先に消えていきます。
    targetMinimum = {
      daily = 30;
      monthly = 12;
      yearly = 5;
    };
    targetLimit = {
      daily = 90;
      monthly = 60;
      yearly = 20;
    };
    # 中から消したファイルを早く探せるように、1時間ごとに転送します。
    # snapperがスナップショットを作る毎時0分からずらします。
    onCalendar = "*-*-* *:30:00";
  };

  # 残すディレクトリを置く場所を、`nosuid`と`nodev`の付いたマウントにします。
  # 残すディレクトリはidmapで渡すので、所有者の数値のIDがホストとコンテナで同じになり、
  # 中のrootはそこへホストのrootの所有のファイルを作れます。
  # setuidを付けた実行ファイルを置かれると、
  # ホストの権限の無いユーザが実行するだけでホストのrootになれてしまいます。
  # 置く場所は`nosuid`の無い`/`の上なので、自分自身へのbind mountを重ねて付けます。
  # `samba.nix`の状態のディレクトリと同じやり方です。
  # ホームディレクトリを含んでいて、中で作った実行ファイルを動かすので、`noexec`は付けません。
  # コンテナへのidmapのbindはこのマウントを複製するので、コンテナの中でも同じフラグになります。
  # 中の`sudo`は`/run/wrappers`にあるので、影響を受けません。
  # マウントポイントが無ければsystemdが作り、
  # その下のディレクトリは、マウントの後に下の`tmpfiles`が作ります。
  fileSystems.${persistRoot} = {
    device = persistRoot;
    fsType = "none";
    options = [
      "bind"
      "nosuid"
      "nodev"
    ];
  };

  # 出口はインターネットと自宅LANです。
  # 他のコンテナには届きません。
  # 自宅LANを許すのは、持ち込まれたコードではなく自分のエージェントが操作する環境だからです。
  # tailnetへは中のtailscaledがWireGuardで繋ぎます。
  # 自宅LANを塞ぐと、bulletのような同じLANのホストとも直接繋げずに中継になります。
  local.machineEgress.${name} = {
    internet = true;
    inherit lan;
  };

  systemd = {
    # `snapshots-to-noa.nix`の転送先と同じく、
    # snapperのために`SUBVOLUME`とその中の`.snapshots`をサブボリュームにします。
    # ホストの一般ユーザから中のファイルを辿れないように、`stateRoot`はrootだけが辿れるようにします。
    # コンテナへは残すディレクトリを個別にbind mountするので、中からの見え方には影響しません。
    tmpfiles.rules = [
      "v ${stateRoot} 0700 root root -"
      "v ${stateRoot}/.snapshots 0700 root root -"
    ]
    ++ lib.mapAttrsToList (
      guestPath: directory:
      let
        # tmpfilesは`:`を前に付けた所有者とモードを、作る時にだけ使う。
        onCreate = lib.optionalString directory.onlyOnCreate ":";
      in
      "d ${hostPathOf guestPath} ${onCreate}${directory.mode} ${onCreate}${uidOf directory.user} ${onCreate}${gidOf directory.group} -"
    ) guest.local.guestPersist;

    services = {
      "container@${name}".serviceConfig = {
        # 中のシステムを中から切り替えるのに`sudo`が要るので外します。
        # 掛けたままだと`nixos/container/hardening.nix`に書いた通りコンテナの中身全体に効いて、
        # 中で`sudo`が使えません。
        NoNewPrivileges = lib.mkForce false;
        # seminarの他の処理のために1スレッドを残します。
        # 中のユーザが頼んだNixのビルドはseminarのnix-daemonの側で動くので、ここには入りません。
        # 入るのは評価や、Nixを通さずに中で直接動かすビルドとテストです。
        # CPUQuotaはスレッド数×100%で指定する必要があります。
        CPUQuota = "${toString (config.local.cpuBudgetThreads * 100)}%";
        # 公開しているサービスを巻き込まないための上限です。
        # GitHub Actionsのランナのコンテナと同じ大きさにしています。
        # ホストのメモリを確保しておくわけではありません。
        MemoryMax = "32G";
      };

      "${name}-profile-seed" = {
        description = "Seed the system profile of the ${name} container";
        requiredBy = [ "container@${name}.service" ];
        before = [ "container@${name}.service" ];
        # 既にプロファイルがあれば何もしません。
        # 条件に合わずに飛ばされたユニットは、失敗ではないのでコンテナの起動を止めません。
        unitConfig.ConditionPathExists = "!${profileDirectory}/system";
        # リンクを置くだけなので、プロファイルのディレクトリへの書き込みの他は閉じます。
        serviceConfig = hardening.isolated // {
          Type = "oneshot";
          ExecStart = lib.getExe seedProfile;
          ReadWritePaths = [ "/nix/var/nix/profiles" ];
        };
      };
    };
  };

  # 外枠と中の構成は別々に評価されるので、片方だけを書き換えると黙ってずれます。
  assertions = [
    {
      assertion = guest.boot.isNspawnContainer;
      message = "${name}: 中の構成がNixOS Containerのゲストになっていません";
    }
    {
      assertion = guest.local.cpuTarget == config.local.cpuTarget;
      message = "${name}: 中の構成の`local.cpuTarget`が、動かすホストのCPUと食い違っています";
    }
    {
      assertion =
        lib.versions.major guest.local.postgresql.package.version
        == lib.versions.major config.containers.postgresql.config.services.postgresql.package.version;
      message = "${name}: 中の構成の`local.postgresql.package`のメジャーバージョンが、PostgreSQLのコンテナと食い違っています";
    }
    {
      assertion = lib.all (address: (guest.networking.hosts.${address} or [ ]) == caddyHosts.${address}) (
        lib.attrNames caddyHosts
      );
      message = "${name}: 中の構成の`networking.hosts`が、ホスト上のCaddyへ向ける名前(${builtins.toJSON caddyHosts})と食い違っています";
    }
    {
      # コンテナは`ephemeral`なので、外に置くと再起動のたびにホスト鍵が変わります。
      assertion =
        guest.services.openssh.hostKeys != [ ]
        && lib.all (
          key:
          lib.any (directory: lib.hasPrefix "${directory}/" key.path) (lib.attrNames guest.local.guestPersist)
        ) guest.services.openssh.hostKeys;
      message = "${name}: 中のsshdのホスト鍵が、残すディレクトリの外にあります";
    }
  ];
}
