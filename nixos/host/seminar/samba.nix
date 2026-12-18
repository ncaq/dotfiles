/**
  ファイル共有のSambaを、NixOS Containerの中で動かす。

  smbdはrootで待ち受けて、接続ごとに認証したユーザへ切り替える。
  乗っ取られるとroot相当になるので、
  `nixos/container/template.nix`の既定の`pick`のユーザ名前空間を持つコンテナへ閉じ込めて、
  コンテナの外では高位のUIDで動かす。
  下に書くbindしたディレクトリを除いて、ホストのどのファイルも持たない。
  コンテナから見えるホストのファイルは、
  共有の`/mnt/noa/chihiro`と、
  状態の`/var/lib/samba`とログの`/var/log/samba`とNix storeだけになる。
  ネットワークもホストから分けて、
  コンテナからはどこへも出られないようにする(下の`local.machineEgress`)。
  コンテナの中のsmbdは、ホストで動かしていた時と同じく`confinement`でも閉じ込める。

  # bindしたディレクトリ

  bindした3つのディレクトリはidmapで数値のIDをホストと同一視するので、
  その中ではコンテナの中のrootが作ったファイルはホストのrootの持ち物になる。
  コンテナのrootを奪われると、setuidの実行ファイルを置かれてホストで実行される恐れがある。
  なので3つとも、ホストでは`nosuid`の付いたマウントの上に置く。
  共有の`/mnt/noa`とログの`/var/log`は、元から`restrictMountOptions`の付いたマウントにある。
  状態の`/var/lib/samba`は`nosuid`の無い`/`の上にあるので、
  自分自身へのbind mountを重ねて付ける(下の`fileSystems`)。

  # ホストに残すもの

  - 445番の待ち受けと、繋いでよい相手を絞るfirewall
  - Windowsのネットワーク探索に応答するWS-Discovery(wsdd)
  - mDNSでの広告(avahi)
  - Sambaのゴミ箱の掃除

  探索と広告はLANのマルチキャストを受け取って応答するので、
  ネットワークを分けたコンテナの中では動かせない。
  どちらもホストの名前と445番を知らせるだけで、共有の中身には触れない。
  ゴミ箱の掃除も共有の中のファイルを日数で消すだけなので、
  ホストのsystemd-tmpfilesに任せる。

  # 445番の中継

  ホストの445番はsystemdのソケットが待ち受けて、
  `systemd-socket-proxyd`がコンテナの445番へTCPを中継する。

  DNATでコンテナへ転送しないのは、
  LANのクライアントがリンクローカルIPv6で繋いでくることがあるため。
  wsddで見つけた相手へ、WindowsはリンクローカルIPv6で繋ぎに来ることがある。
  Linuxは送信元がリンクローカルのパケットを他のインタフェースへ転送しないので、
  DNATではコンテナへ届かない。
  ホストで受けてから中継すれば送信元のアドレスによらず届き、
  繋いでよい相手は今まで通りホストのinputのfirewallで絞れる。

  中継するので、smbdからは全ての接続がホストのvethのアドレスから来たように見える。
  `smbstatus`やログにはクライアントのアドレスが出ない。
  認証はユーザとパスワードで行っていて、
  smbdの側ではアドレスで絞っていないので、それで困ることは無い。
*/
{
  lib,
  config,
  hardening,
  restrictMountOptions,
  socketProxyd,
  username,
  ...
}:
let
  lanInterface = config.local.lan.interface;
  lanIpv4Subnet = config.local.lan.ipv4Subnet;
  tailscaleInterface = config.services.tailscale.interfaceName;
  tailscaleIpv4Range = config.local.tailscale.ipv4Range;
  tailscaleIpv6Range = config.local.tailscale.ipv6Range;
  addr = config.machineAddresses.samba;
  # コンテナの中の`config`はコンテナ自身のものになるので、ホストの値はここで束縛しておく。
  hostName = config.networking.hostName;
  inherit (config.users.users.${username}) uid;
  smbPort = 445;
  chihiroPath = "/mnt/noa/chihiro";
  # 共有のルートからの相対パス。`recycle:repository`はこの下にユーザごとのディレクトリを作る。
  recycleDir = ".recycle";
  # パスワードのデータベースと、ローカルのドメインのSIDを持つ`secrets.tdb`を置く場所。
  # コンテナを作り直しても同じSIDとパスワードを使い続けるために残す。
  # ホストでSambaを動かしていた時と同じパスにして、その時の状態をそのまま引き継ぐ。
  stateDir = "/var/lib/samba";
  # smbdのログ。
  # 調査の時に上げた詳しいログを、コンテナを作り直しても読めるようにホストに残す。
  # 大きくなりすぎないように、Samba自身が`max log size`(既定で5000KiB)を超えたら`.old`へ回す。
  logDir = "/var/log/samba";
  # sops-nixの秘密情報と、コンテナへ渡すcredentialの名前を兼ねる。
  passwordCredential = "samba-password";
in
{
  containers.samba = {
    # 共有の中のファイルはホストのユーザの`ncaq`が持っている。
    # idmapで同じ数値のIDのまま見せて、
    # コンテナの中の`ncaq`へ切り替えたsmbdがそのまま読み書きできるようにする。
    # 状態とログのファイルはrootが持っていて、こちらもコンテナの中のrootの持ち物に見える。
    # どれもbtrfsの上にあり、idmapped mountに対応している。
    local.idmapBindMounts = lib.genAttrs [ chihiroPath stateDir logDir ] (path: {
      hostPath = path;
      isReadOnly = false;
    });
    # sops-nixの秘密情報はidmapped mountできないramfsにあるので、
    # nspawnがホストのrootとして読んで、コンテナのPID 1のcredentialへ渡す。
    extraFlags = [
      "--load-credential=${passwordCredential}:${config.sops.secrets.${passwordCredential}.path}"
    ];
    config =
      { config, ... }:
      {
        # 共有のファイルの所有者と同じIDのユーザ。
        # `isNormalUser`の既定の主グループは`users`で、ホストの`ncaq`と同じGIDになる。
        users.users.${username} = {
          isNormalUser = true;
          inherit uid;
        };

        # 繋いでくるのはホストの中継と監視だけで、どちらもvethのホスト側のアドレスから来る。
        # 他のコンテナからの転送はホストの`local.machineEgress`が落とすが、
        # ここでも送信元を絞って多層にする。
        networking.firewall.extraInputRules = ''
          ip6 saddr ${addr.host6} tcp dport ${toString smbPort} accept comment "SMB from the host"
        '';

        services.samba = {
          enable = true;
          # 待ち受けは上の`networking.firewall.extraInputRules`で開ける。
          openFirewall = false;
          # NetBIOSの名前解決とブラウズを担うデーモン。
          # NetBIOSを使わない理由は下の`disable netbios`に書いてある。
          nmbd.enable = false;
          # ドメインのユーザやグループをNSSやPAMへ見せるデーモン。
          # ドメインに参加しない単体のサーバで、
          # ユーザは`/etc/passwd`とSamba自身のpassdbだけで解決するので使わない。
          # rootで動き続けるデーモンを1つ減らす。
          winbindd.enable = false;
          settings = {
            global = {
              # 基本設定
              # ワークグループは書かない。
              # 既定の`WORKGROUP`のままで、NetBIOSを使わないので他の値にする理由も無い。
              #
              # NetBIOSの名前は既定ではホスト名から導くが、
              # コンテナのホスト名はコンテナの名前の`samba`になるので、ホストの名前を書く。
              # この名前はクライアントに見えるサーバの名前になるのに加えて、
              # ローカルのドメインのSIDは`secrets.tdb`にこの名前で記録されている。
              # 変わるとSIDが作り直されて、ユーザのSIDも変わってしまう。
              "netbios name" = hostName;
              "server string" = "Seminar Home Server";
              # セキュリティ設定
              "security" = "user"; # ユーザ認証必須
              "map to guest" = "never"; # ゲストアクセス禁止
              #
              # NetBIOSは使わない。
              # SMB2以降は445番へ直接繋ぐので、NetBIOSのセッション(139番)が要るのはSMB1の時代のクライアントだけで、
              # Sambaは既定でSMB1を受け付けないのでそういうクライアントはどのみち繋がらない。
              # 名前の解決はtailnetのMagicDNSかmDNS(ホストのavahi)で、
              # Windowsのエクスプローラへの表示はWS-Discovery(ホストのsamba-wsdd)で足りる。
              # NetBIOSはIPv4だけのプロトコルで、
              # nmbdはコンテナのvethも含む全てのインタフェースへ届かないブロードキャストを投げ続けていた。
              "disable netbios" = "yes";
              # 既定の待ち受けは`tcp, nbt`で、`disable netbios`だけでは`nbt`(139番)が残るので、
              # 445番へ直接繋ぐ`tcp`だけにする。
              "server smb transports" = "tcp";
              # マルチチャネルは使わない。
              # 有効だとsmbdはクライアントに自分のインタフェースのアドレスを教えて、
              # クライアントはそこへ追加の接続を張りに来る。
              # コンテナのアドレスはLANやtailnetからは届かないので、その接続は必ず失敗する。
              "server multi channel support" = "no";
            };
            "chihiro" = {
              "path" = chihiroPath;
              "browsable" = "yes";
              "read only" = "no"; # 書き込み可能に設定
              "guest ok" = "no";
              "valid users" = username;
              "create mask" = "0664";
              "directory mask" = "0775";
              # ゴミ箱
              # Sambaには古いものを消す機能が無いので、掃除はホストのsystemd.tmpfilesが行う。
              "vfs objects" = "recycle";
              "recycle:repository" = "${recycleDir}/%U";
              "recycle:keeptree" = "yes";
              "recycle:versions" = "yes";
            };
          };
        };

        systemd.services = {
          # コンテナの外では無権限のUIDだが、
          # コンテナの中ではrootとして共有の全てのファイルとユーザのパスワードのデータベースを扱える。
          # コンテナの中にも、平文のパスワードのcredentialのようにsmbdが読む必要の無いものがあるので、
          # 見える場所と書ける場所を必要なものだけにして、
          # capabilityとシステムコールも必要なものへ絞る。
          #
          # 禁止する場所を並べるのではなく、
          # `confinement`で空のルートへ必要なものだけをbind mountする。
          #
          # 閉じ込めを変えて何かが足りなくなっても、smbdのログにはエラーが残らないことがある。
          # seccompに止められた接続のプロセスは`SIGSYS`で黙って落ち、
          # クライアントからは`df`が`EAGAIN`になるように見える。
          # 変えた後は繋ぎ直して`df`し、`SIGSYS`で落ちたものが無いかを、
          # ホストの`coredumpctl list`と`nixos-container run samba -- coredumpctl list`の両方で確かめる。
          # journalへはログレベル0の一部しか出ないので、
          # `nixos-container run samba -- smbcontrol smbd debug 10`で上げた詳しいログは、
          # ホストの`/var/log/samba/log.smbd`で読む。
          #
          # 共有のマウントは、ホストの`container@samba`が`RequiresMountsFor`で待つ。
          # `local.idmapBindMounts`が足していて、
          # マウントされていない時はコンテナごと起動しない。
          samba-smbd = {
            confinement = {
              enable = true;
              # `ExecStart`だけでなく、
              # `LD_LIBRARY_PATH`で渡されるNSSのモジュールもNix storeから見えるようにする。
              fullUnit = true;
              # シェルを呼ぶ設定(`add user script`など)は使っていない。
              binSh = null;
            };
            serviceConfig = hardening.network // {
              # `confinement`は既定でユーザ名前空間も分けるが、
              # それではコンテナのユーザへ切り替えられず、ファイルの所有者も合わなくなる。
              PrivateUsers = false;
              CapabilityBoundingSet = [
                # 445番で待ち受ける。
                "CAP_NET_BIND_SERVICE"
                # 認証したユーザへ切り替える。
                "CAP_SETGID"
                "CAP_SETUID"
                # ユーザを問わず共有の中を扱う。
                "CAP_CHOWN"
                "CAP_DAC_OVERRIDE"
                "CAP_DAC_READ_SEARCH"
                "CAP_FOWNER"
                # 他のユーザが所有するファイルにoplock用のleaseを掛ける。
                "CAP_LEASE"
                # ユーザへ切り替えた子プロセスへシグナルを送る。
                "CAP_KILL"
              ];
              # 空き容量やクォータを聞かれた時に、共有のファイルシステムのクォータを読む。
              # `@system-service`には無く、seccompに止められると接続のプロセスごと`SIGSYS`で落ちる。
              # 設定を変える操作や他のユーザの分を読む操作は`CAP_SYS_ADMIN`が要り、
              # 上の`CapabilityBoundingSet`に無いので、許しても読めるのは接続したユーザの分だけになる。
              SystemCallFilter = hardening.network.SystemCallFilter ++ [ "quotactl" ];
              RestrictAddressFamilies = hardening.network.RestrictAddressFamilies ++ [
                # インタフェースの一覧をnetlinkで取る。
                "AF_NETLINK"
              ];
              # `/run/samba`を起動のたびに用意する。
              # tmpfilesには無く、smbdは自分で作ろうとするが、
              # 無いパスはbind mountできない。
              RuntimeDirectory = [ "samba" ];
              BindPaths = [
                chihiroPath
                "/var/cache/samba"
                stateDir
                logDir
                # smbdはビルド時に決まった`/var/run`と`/var/lock`の側のパスを使う。
                # コンテナの中ではどちらも`/run`へのシンボリックリンクだが、空のルートには無い。
                "/run/samba:/var/run/samba"
                "/run/lock/samba:/var/lock/samba"
              ];
              BindReadOnlyPaths = [
                "/etc/samba/smb.conf"
                # 接続してきたユーザのuidとgidを引く。
                # ファイル単位のbind mountなので、ユーザを増減させた時はsmbdを再起動するまで反映されない。
                "/etc/group"
                "/etc/nsswitch.conf"
                "/etc/passwd"
                # ログの時刻。
                "-/etc/localtime"
                # クォータを問い合わせられた時に、共有のパスからマウントを引くために読む。
                # 無いと接続のたびに`sys_path_to_bdev() failed`をエラーとして出す。
                # コンテナの中では`/proc/self/mounts`へのシンボリックリンク。
                "/etc/mtab"
              ];
            };
          };

          samba-password-setup = {
            description = "Setup Samba password for ${username}";
            requires = [ "samba-smbd.service" ];
            after = [ "samba-smbd.service" ];
            bindsTo = [ "samba-smbd.service" ];
            wantedBy = [ "multi-user.target" ];
            # smbpasswdはrootが所有する/var/lib/samba配下のpassdbを直接更新するだけで、
            # 追加のcapabilityもネットワーク通信も不要なので、
            # UNIXソケットのみ許可のハードニングまで絞る。
            # 平文のSMBパスワードを読むユニットなので絞る価値が大きい。
            serviceConfig = hardening.unixSocket // {
              Type = "oneshot";
              RemainAfterExit = true;
              # コンテナのPID 1のcredentialを、このユニットへ複製する。
              LoadCredential = "${passwordCredential}:/run/credentials/@system/${passwordCredential}";
              # tdbのロックやキャッシュに触る可能性があるディレクトリは、
              # `-`プレフィックスで存在する場合のみ書き込みを許可する。
              ReadWritePaths = [
                stateDir
                "-/var/cache/samba"
                "-/var/lock/samba"
                "-/run/samba"
              ];
            };
            script = ''
              set -euo pipefail
              PASSWORD=$(cat "$CREDENTIALS_DIRECTORY/${passwordCredential}")
              # smbpasswdはパスワードを2回(確認用)読み取る
              (echo "$PASSWORD"; echo "$PASSWORD") | ${lib.getExe' config.services.samba.package "smbpasswd"} -a -s ${username}
            '';
          };
        };
      };
  };

  # 状態のディレクトリを`nosuid`などの付いたマウントにする。
  # 理由は冒頭の「bindしたディレクトリ」に書いた。
  # smbdはここに実行ファイルもデバイスファイルも置かないので、`restrictMountOptions`を全て付けられる。
  # コンテナへのidmapのbindはこのマウントを複製するので、コンテナの中でも同じフラグになる。
  # マウントポイントが無ければsystemdが作るので、bindの元も同時に揃う。
  fileSystems.${stateDir} = {
    device = stateDir;
    fsType = "none";
    options = [ "bind" ] ++ restrictMountOptions;
  };

  # smbdは繋いできたクライアントへ応答するだけで、自分から外へ出る理由が無い。
  local.machineEgress.samba = { };

  services = {
    # Windows 10/11のネットワーク探索で表示されるように
    samba-wsdd = {
      enable = true;
      # 探索はLANの中でしか意味が無いので、LANのインタフェースに限定する。
      interface = lanInterface;
      openFirewall = false;
    };
    # Avahi/mDNSで Samba サービスをアドバタイズ
    avahi.extraServiceFiles = {
      smb = ''
        <?xml version="1.0" standalone='no'?><!--*-nxml-*-->
        <!DOCTYPE service-group SYSTEM "avahi-service.dtd">
        <service-group>
          <name replace-wildcards="yes">%h</name>
          <service>
            <type>_smb._tcp</type>
            <port>${toString smbPort}</port>
          </service>
        </service-group>
      '';
    };
  };

  # SMB本体はLANとtailnetの両方から、
  # WS-Discoveryの探索はLANからだけ受け付ける。
  # tailnetの端末はMagicDNS名で直接繋ぐので探索は要らない。
  #
  # SMBの445番はホストの全てのアドレスで待ち受けて(下の`samba-proxy`のソケット)、
  # 繋いでよい相手はここで絞る。
  #
  # インタフェースだけでなく送信元アドレスでも絞る。
  # LANのインタフェースにはグローバルIPv6アドレスも付いていて、
  # インタフェース単位の許可ではインターネットからそこへ届く経路を塞げないため。
  # LANのIPv6はリンクローカルだけ許す。
  # wsddはIPv6のマルチキャストでも探索に応答し、
  # LAN内のWindowsが探索で見つけた相手へIPv6で繋ぎに来ることがあるが、
  # リンクローカルならインターネットからは届かない。
  networking.firewall.extraInputRules = ''
    iifname "${lanInterface}" ip saddr ${lanIpv4Subnet} tcp dport { ${toString smbPort}, 5357 } accept comment "SMB and wsdd from LAN"
    iifname "${lanInterface}" ip saddr ${lanIpv4Subnet} udp dport 3702 accept comment "wsdd from LAN"
    iifname "${lanInterface}" ip6 saddr fe80::/10 tcp dport { ${toString smbPort}, 5357 } accept comment "SMB and wsdd from LAN link-local IPv6"
    iifname "${lanInterface}" ip6 saddr fe80::/10 udp dport 3702 accept comment "wsdd from LAN link-local IPv6"
    iifname "${tailscaleInterface}" ip saddr ${tailscaleIpv4Range} tcp dport ${toString smbPort} accept comment "SMB from tailnet"
    iifname "${tailscaleInterface}" ip6 saddr ${tailscaleIpv6Range} tcp dport ${toString smbPort} accept comment "SMB from tailnet"
  '';

  systemd = {
    tmpfiles.rules = [
      # Sambaのゴミ箱へ入ってから、通常のゴミ箱と同じ日数が経ったものを消す。
      # Sambaはファイルを1つずつゴミ箱へ移動するので、その時にctimeが更新される。
      # systemd-tmpfilesはatimeとmtimeとctimeの全てが期限より古いファイルだけを消すため、
      # 元のファイルがどれだけ古くても、ゴミ箱へ入ってからの日数で数えられる。
      # `e`は中身だけを掃除して、ディレクトリ自体は作りも消しもしない。
      "e ${chihiroPath}/${recycleDir} - - - ${toString config.local.trash.retentionDays}d"
      # コンテナへbind mountする元。
      # 中身はコンテナの中のSambaが作る。
      "d ${stateDir} 0755 root root -"
      "d ${logDir} 0755 root root -"
    ];

    services."container@samba" = {
      requires = [ "sops-install-secrets.service" ];
      after = [ "sops-install-secrets.service" ];
    };

    services.samba-proxy = {
      description = "Forward SMB connections to the Samba container";
      requires = [ "container@samba.service" ];
      after = [ "container@samba.service" ];
      serviceConfig = socketProxyd {
        address = addr.guest6;
        port = smbPort;
      };
    };
    sockets.samba-proxy = {
      description = "SMB socket forwarded to the Samba container";
      # ポートだけを書くと、IPv4とIPv6の両方のホストの全てのアドレスで待ち受ける。
      # 繋いでよい相手は上の`networking.firewall.extraInputRules`で絞る。
      listenStreams = [ (toString smbPort) ];
      wantedBy = [ "sockets.target" ];
    };
  };

  sops.secrets.${passwordCredential} = {
    sopsFile = ../../../secrets/samba.yaml;
    key = "password";
    mode = "0400";
    # パスワードを変えた時にコンテナのcredentialとpassdbを新しい値でやり直す。
    restartUnits = [ "container@samba.service" ];
  };
}
