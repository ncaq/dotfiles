/**
  コンテナとmicroVMの中のログをホストで受けて、
  ホストから同じコマンドで読めるようにする。

  中のjournalは、構造化されたフィールドを保ったままホストへ送らせている。
  送り方と、その方法にしている理由は`journal-forward.nix`に書いている。
  コンソールの出力はここでは受けないので、`machine-log`では読めない。
  コンソールの扱いはマシンの種類ごとの層の`log.nix`に書いている。
  使い方はリポジトリのCLAUDE.mdに書いている。

  コマンドにしているのは、
  ログを置くディレクトリを知らなくても、マシンの名前だけで読めるようにするため。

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

  # ホストのjournaldが書くのは`/var/log/journal/<machine-id>`だけなので、
  # ホストのjournalには混ざらない。
  logDirectoryOf = name: "/var/log/journal/remote/${name}";

  # 受け手の`systemd-journal-remote`が書いたファイルを、同じパッケージの`journalctl`で読む。
  machineLog = pkgs.machine-log.override {
    selectors = lib.genAttrs machineNames (name: "--directory=${logDirectoryOf name}");
    systemd = config.systemd.package;
  };
in
{
  config = lib.mkIf (machineNames != [ ]) {
    environment = {
      systemPackages = [ machineLog ];

      # nixpkgsの`services.journald.remote`は、
      # TCPのポートでHTTPを受けるインスタンスを1つ作ることしかできないので使わない。
      # あちらも同じファイルを作るので、有効にすると定義が衝突して評価が止まる。
      #
      # `MaxUse=`を受け手ごとに設定する方法がsystemd 260には無いので、上限は全ての受け手で共通になる。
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
      # ホストの既定のjournalと同じく、`wheel`と`adm`のユーザがsudo無しで読めるようにする。
      # systemdのtmpfilesが`/var/log/journal/<machine-id>`へ付けているのと同じACLを、
      # マシンごとのディレクトリへ付ける。
      # 受け手が作るファイルはディレクトリの既定のACLを引き継ぐ。
      # ディレクトリを`LogsDirectory=`で作らないのは、
      # systemdが作るディレクトリは親の既定のACLを引き継がず、
      # そこへ書かれるファイルも読めなくなるため。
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
