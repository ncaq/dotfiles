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

  ソケットのパスと、そこへマシンの中から届くように繋ぐことは、
  マシンの種類ごとの層が`local.machines.<名前>.logSocket`と一緒に受け持つ。
  コンテナは`nixos/container/log.nix`、microVMは`nixos/microvm/log.nix`で、
  それぞれのコンソールの扱いもそちらに書いている。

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
  CIのランナでは持ち込まれたコードが動くので、
  これは証跡を消す手段になる。

  マシンごとに受け手もディレクトリも分けていて、
  `systemd-journal-remote`は上限を超えた時に書いているディレクトリの中の古いファイルだけを消す。
  ゲストの中に留まっている限り、
  大量に書くゲストが押し出せるのは、そのゲスト自身の古いログだけになる。
  ゲストがVMMや受け手を乗っ取った場合にこれが崩れることは、
  `journal-forward.nix`に書いている。
  上限は`journal-remote.conf`の`MaxUse=`で、
  受け手ごとに設定する方法がsystemd 260には無いので、全ての受け手で共通になる。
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
  machines = config.local.machines;
  machineNames = lib.attrNames machines;

  # マシンのログを書くディレクトリ。
  logDirectoryOf = name: "/var/log/journal/remote/${name}";

  # コマンドの中身は`pkgs/machine-log`にあります。
  # このホストのマシンの一覧と、稼働中のsystemdと同じパッケージの`journalctl`を渡します。
  machineLog = pkgs.machine-log.override {
    selectors = lib.genAttrs machineNames (name: "--directory=${logDirectoryOf name}");
    systemd = config.systemd.package;
  };
in
{
  config = lib.mkIf (machineNames != [ ]) {
    environment = {
      systemPackages = [ machineLog ];

      # nixpkgsの`services.journald.remote`も同じファイルを作るので、
      # あちらを有効にすると定義が衝突して評価が止まる。
      etc."systemd/journal-remote.conf".text = ''
        [Remote]
        MaxUse=${journalForward.maxUse}
      '';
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

      sockets = lib.mapAttrs' (
        name: m:
        lib.nameValuePair "machine-log-receiver@${name}" {
          description = "Socket receiving the journal of machine ${name}";
          wantedBy = [ "sockets.target" ];
          listenStreams = [ m.logSocket ];
        }
      ) machines;

      services."machine-log-receiver@" = {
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
    };
  };
}
