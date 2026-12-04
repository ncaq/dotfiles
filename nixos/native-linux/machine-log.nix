/**
  コンテナとmicroVMの中のログをホストで受けて、
  ホストから同じコマンドで読めるようにする。

  中のjournalは、構造化されたフィールドを保ったままホストへ送らせている。
  送り方と、その方法にしている理由は`journal-forward.nix`に書いている。
  ここではホストでマシンごとに受けて書き、
  それを読む`machine-log`コマンドを提供する。

  ```console
  machine-log                    # マシンの一覧
  machine-log forgejo            # forgejoのコンテナのログ
  machine-log mcp-nixos -f       # 引数はjournalctlへそのまま渡る
  machine-log garage -b --grep=error
  machine-log forgejo _SYSTEMD_UNIT=forgejo.service
  ```

  コマンドにしているのは、
  ログを置くディレクトリを知らなくても、マシンの名前だけで読めるようにするため。

  # 受け手

  マシンごとに`machine-log-receiver@<名前>.socket`がソケットを用意して、
  最初の接続で`machine-log-receiver@<名前>.service`の`systemd-journal-remote`を起動する。
  受けたログは`/var/log/journal/remote/<名前>/`へjournalのファイルとして書く。

  ホストの既定のjournalと同じく、`wheel`と`adm`のユーザがsudo無しで読めるようにする。
  systemdのtmpfilesが`/var/log/journal/<machine-id>`へ付けているのと同じACLを、
  マシンごとのディレクトリへ付ける。
  受け手が作るファイルはディレクトリの既定のACLを引き継ぐ。
  ディレクトリを`LogsDirectory=`で作らないのは、
  systemdが作るディレクトリは親の既定のACLを引き継がず、
  そこへ書かれるファイルも読めなくなるため。
  ホストのjournaldが書くのは`/var/log/journal/<machine-id>`だけなので、
  ホストのjournalには混ざらない。

  nixpkgsの`services.journald.remote`は、
  TCPのポートでHTTPを受けるインスタンスを1つ作ることしかできないので使わない。

  # 押し出し

  ゲストが書く量はゲストが決められる。
  journalのファイルは上限に達すると古いものから消されるので、
  保存先を共有すると、大量に書くゲストが他のログを押し出せる。
  CIのランナのmicroVMでは持ち込まれたコードがrootで動くので、
  これは証跡を消す手段になる。

  マシンごとに受け手もディレクトリも分けていて、
  `systemd-journal-remote`は上限を超えた時に書いているディレクトリの中の古いファイルだけを消す。
  ゲストの中に留まっている限り、
  大量に書くゲストが押し出せるのは、そのゲスト自身の古いログだけになる。
  ゲストがVMMや受け手を乗っ取った場合にこれが崩れることは、
  `journal-forward.nix`に書いている。
  上限は`journal-remote.conf`の`MaxUse=`で、
  受け手ごとに設定する方法がsystemd 260には無いので、全ての受け手で共通になる。

  # コンソール

  ゲストのjournaldはもうコンソールへ書かないが、
  コンソールにはカーネルの出力とブートの表示が流れる。
  これらはこれまで通りホストのjournalに入り、`machine-log`では読めない。

  - コンテナ: 既定のjournalの`container@<名前>.service`。`journalctl --unit`で読む
  - microVM: マシンと同じ名前のjournalのnamespace。`journalctl --namespace`で読む

  microVMのコンソールもゲストが好きに書ける経路なので、
  上と同じ理由で、VMごとのnamespaceへ分けて既定のjournalを押し出せないようにしている。

  コンテナのコンソールにも同じ`LogNamespace`を付けると、コンテナが起動しなくなる。
  systemdはnamespaceのソケットを見せるためにサービスをマウント名前空間へ入れるが、
  その中ではnspawnの`--ephemeral`が、
  `Failed to create ephemeral snapshot: Too many open files`で失敗する。
  ブートテストのpostgresqlのコンテナで確かめた。
  コンテナのコンソールに流れるのはブートの表示だけなので、分けていない。
*/
{
  lib,
  config,
  pkgs,
  hardening,
  journalForward,
  ...
}:
let
  containerNames = lib.attrNames config.containers;
  # microVMのホストモジュールを取り込んでいないホストでは`config.microvm`自体が無い。
  vmNames = lib.attrNames (config.microvm.vms or { });
  machineNames = containerNames ++ vmNames;
  duplicated = lib.intersectLists containerNames vmNames;

  # マシンのログを書くディレクトリ。
  logDirectoryOf = name: "/var/log/journal/remote/${name}";

  # コンテナへ見せるソケットを置く、ホストのディレクトリ。
  # ソケットだけでなくディレクトリごと見せるのは、
  # 受け手のソケットが作り直されてもコンテナから同じパスで届くようにするため。
  containerSocketDirOf = name: "/run/machine-log/${name}";
  # コンテナの中から見たソケットのディレクトリ。
  containerSocketDir = "/run/machine-log";

  # 受け手のソケットのパス。
  # microVMの分はcloud-hypervisorがvsockのポートへの接続を繋ぐ先で、
  # 作業ディレクトリの`<vsockのソケット>_<ポート>`になる。
  # vsockのソケットの名前はmicrovm.nixの既定の`notify.vsock`で、
  # それに頼っていることは`nixos/host/seminar/microvm-log.nix`で確かめている。
  socketPathOf =
    name:
    if config.containers ? ${name} then
      "${containerSocketDirOf name}/socket"
    else
      "${config.microvm.stateDir}/${name}/notify.vsock_${toString journalForward.vsockPort}";

  # namespaceごとのjournalの上限。
  # 何も書かないとnamespaceごとにファイルシステムの10%(最大4G)まで使う。
  # 受け手が書くマシンごとのディレクトリの上限も同じ値にする。
  maxUse = "1G";

  # コマンドの中身は`pkgs/machine-log`にあります。
  # このホストのマシンの一覧と、稼働中のsystemdと同じパッケージの`journalctl`を渡します。
  machineLog = pkgs.machine-log.override {
    selectors = lib.genAttrs machineNames (name: "--directory=${logDirectoryOf name}");
    systemd = config.systemd.package;
  };
in
{
  options.containers = lib.mkOption {
    type = lib.types.attrsOf (
      lib.types.submodule (
        { name, ... }:
        {
          config = {
            # 読み取り専用で渡しても、UNIXソケットへの接続には書き込みのマウントは要らない。
            # `privateUsers = "pick"`のコンテナからはホストのrootの所有に見えないが、
            # ディレクトリは`0755`でソケットは誰でも繋げる`0666`なので届く。
            bindMounts.${containerSocketDir} = {
              hostPath = containerSocketDirOf name;
              isReadOnly = true;
            };
            config = journalForward.guestModule "${containerSocketDir}/socket";
          };
        }
      )
    );
  };

  config = lib.mkIf (machineNames != [ ]) {
    environment = {
      systemPackages = [ machineLog ];

      etc =
        lib.genAttrs' vmNames (
          name:
          lib.nameValuePair "systemd/journald@${name}.conf" {
            text = ''
              [Journal]
              Storage=persistent
              SystemMaxUse=${maxUse}
            '';
          }
        )
        // {
          # nixpkgsの`services.journald.remote`も同じファイルを作るので、
          # あちらを有効にすると定義が衝突して評価が止まる。
          "systemd/journal-remote.conf".text = ''
            [Remote]
            MaxUse=${maxUse}
          '';
        };
    };

    # ファイルの所有者にする専用ユーザ。
    # `DynamicUser`ではtmpfilesで作るディレクトリの所有者にできない。
    users = {
      users.systemd-journal-remote = {
        isSystemUser = true;
        group = "systemd-journal-remote";
      };
      groups.systemd-journal-remote = { };
    };

    systemd = {
      tmpfiles.settings.machine-log = lib.genAttrs' machineNames (
        name:
        lib.nameValuePair (logDirectoryOf name) {
          d = {
            user = "systemd-journal-remote";
            group = "systemd-journal-remote";
            mode = "0755";
          };
          # `d:`の付いたものは中に作られるファイルが引き継ぐ既定のACL。
          "a+".argument = lib.concatStringsSep "," [
            "d:group:adm:r-x"
            "d:group:wheel:r-x"
            "group:adm:r-x"
            "group:wheel:r-x"
          ];
        }
      );

      sockets = lib.genAttrs' machineNames (
        name:
        lib.nameValuePair "machine-log-receiver@${name}" {
          description = "Socket receiving the journal of machine ${name}";
          wantedBy = [ "sockets.target" ];
          listenStreams = [ (socketPathOf name) ];
        }
      );

      services = {
        "machine-log-receiver@" = {
          description = "Receive the journal of machine %i";
          serviceConfig = hardening.unixSocket // {
            # ソケットは`.socket`から受け取り、自分では待ち受けない。
            # 受け取ったソケットはHTTPではなくJournal Export Formatのストリームとして扱われる。
            # 書き先は1つのファイルにして、上限を超えたらそのディレクトリの中で古いものを消させる。
            ExecStart = lib.escapeShellArgs [
              "${config.systemd.package}/lib/systemd/systemd-journal-remote"
              "--split-mode=none"
              "--output=${logDirectoryOf "%i"}/remote.journal"
            ];
            User = "systemd-journal-remote";
            Group = "systemd-journal-remote";
            ReadWritePaths = [ (logDirectoryOf "%i") ];
          };
        };

        # namespaceのjournaldは`ForwardToKMsg=`が無効でも起動時に`/dev/kmsg`を書き込み用に開くが、
        # 上流のユニットは`DevicePolicy=closed`で許していないので、
        # 起動のたびに`Failed to open /dev/kmsg`を警告として出す。
        # 書き込みを許すのではなく`/dev`ごと最小のものに差し替えて`/dev/kmsg`を無くす。
        # 無い時はコンテナの中と同じ扱いになり、journaldはデバッグのログしか出さない。
        # namespaceのjournaldは`/dev/kmsg`を読まず、自分のログも既定のjournalへ送るので、
        # 開けなくても失うものは無い。
        "systemd-journald@".serviceConfig.PrivateDevices = true;
      }
      // lib.genAttrs' vmNames (
        name:
        lib.nameValuePair "microvm@${name}" {
          # `microvm@`はテンプレートなので、このVMの分だけを追加の設定として重ねる。
          overrideStrategy = "asDropin";
          serviceConfig.LogNamespace = name;
          # 最初のエントリから受けられるように、VMより先にソケットを用意する。
          wants = [ "machine-log-receiver@${name}.socket" ];
          after = [ "machine-log-receiver@${name}.socket" ];
        }
      )
      // lib.genAttrs' containerNames (
        name:
        lib.nameValuePair "container@${name}" {
          # bind mountするディレクトリはソケットと一緒に作られるので、
          # ソケットが無いとコンテナが起動しない。
          requires = [ "machine-log-receiver@${name}.socket" ];
          after = [ "machine-log-receiver@${name}.socket" ];
        }
      );
    };

    assertions = [
      {
        assertion = duplicated == [ ];
        message = "machine-log: コンテナとmicroVMで名前が重なっているので、名前からログの場所を決められません: ${lib.concatStringsSep ", " duplicated}";
      }
    ];
  };
}
