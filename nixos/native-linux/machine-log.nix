/**
  コンテナとmicroVMの中のログを、ホストから同じコマンドで読めるようにする。

  全てのコンテナの中のjournalをコンソールへ流して(理由は`journal-to-console.nix`)、
  ホストのjournalに入ったものを読む`machine-log`コマンドを提供する。

  ```console
  machine-log                    # マシンの一覧
  machine-log forgejo            # forgejoのコンテナのログ
  machine-log mcp-nixos -f       # 引数はjournalctlへそのまま渡る
  machine-log garage -b --grep=error
  ```

  コマンドにしているのは、
  コンテナとmicroVMでログの入る場所が違っても、
  マシンの名前だけで読めるようにするため。

  - コンテナ: 既定のjournalの`container@<名前>.service`。`journalctl --unit`で読む
  - microVM: マシンと同じ名前のjournalのnamespace。`journalctl --namespace`で読む

  microVMの中の設定は、
  microVMのホストモジュールを取り込んだホストにしかオプションが無いので、
  そのホストの設定(`nixos/host/seminar/microvm-log.nix`)に置いている。

  # microVMのログはjournalのnamespaceへ分ける

  ゲストが書く量はゲストが決められる。
  journaldは上限に達すると古いファイルから消すので、
  既定のjournalへ入れると、
  大量に書くゲストがホスト自身のログ(sshdやsudoの記録を含む)を押し出せる。
  CIのランナのmicroVMでは持ち込まれたコードがrootで動くので、
  これはホストの証跡を消す手段になる。
  レート制限は量を減らすだけで、
  保存先を共有している限り押し出せることは変わらない。

  namespaceはjournaldのインスタンスも保存先も上限も別なので、
  ゲストがどれだけ書いても消えるのはそのゲスト自身の古いログだけになる。
  VMごとに分けているのは、
  あるVMが他のVMのログを押し出すことも防ぐため。

  # コンテナのログは分けていない

  コンテナにも同じ`LogNamespace`を付けると、コンテナが起動しなくなる。
  systemdはnamespaceのソケットを見せるためにサービスをマウント名前空間へ入れるが、
  その中ではnspawnの`--ephemeral`が、
  `Failed to create ephemeral snapshot: Too many open files`で失敗する。
  ブートテストのpostgresqlのコンテナで確かめた。

  コンテナの中で動くのは自分で選んで入れたサービスで、
  持ち込まれたコードがrootで動くmicroVMとは前提が違う。
  コンテナが大量に書けばホストの古いログは押し出されうるが、
  それは受け入れている。
*/
{
  lib,
  config,
  pkgs,
  journalToConsole,
  ...
}:
let
  containerNames = lib.attrNames config.containers;
  # microVMのホストモジュールを取り込んでいないホストでは`config.microvm`自体が無い。
  vmNames = lib.attrNames (config.microvm.vms or { });
  duplicated = lib.intersectLists containerNames vmNames;

  # マシンの名前から、そのログを選ぶjournalctlの引数への対応。
  selectors =
    lib.genAttrs containerNames (name: "--unit=container@${name}.service")
    // lib.genAttrs vmNames (name: "--namespace=${name}");

  # namespaceごとのjournalの上限。
  # 何も書かないとnamespaceごとにファイルシステムの10%(最大4G)まで使う。
  maxUse = "1G";

  # コマンドの中身は`pkgs/machine-log`にあります。
  # このホストのマシンの一覧と、稼働中のsystemdと同じパッケージの`journalctl`を渡します。
  machineLog = pkgs.machine-log.override {
    inherit selectors;
    systemd = config.systemd.package;
  };
in
{
  options.containers = lib.mkOption {
    type = lib.types.attrsOf (
      lib.types.submodule {
        config.config = journalToConsole;
      }
    );
  };

  config = lib.mkIf (selectors != { }) {
    environment = {
      systemPackages = [ machineLog ];

      etc = lib.genAttrs' vmNames (
        name:
        lib.nameValuePair "systemd/journald@${name}.conf" {
          text = ''
            [Journal]
            Storage=persistent
            SystemMaxUse=${maxUse}
          '';
        }
      );
    };

    systemd.services =
      lib.genAttrs' vmNames (
        name:
        lib.nameValuePair "microvm@${name}" {
          # `microvm@`はテンプレートなので、このVMの分だけを追加の設定として重ねる。
          overrideStrategy = "asDropin";
          serviceConfig.LogNamespace = name;
        }
      )
      // {
        # namespaceのjournaldは`ForwardToKMsg=`が無効でも起動時に`/dev/kmsg`を書き込み用に開くが、
        # 上流のユニットは`DevicePolicy=closed`で許していないので、
        # 起動のたびに`Failed to open /dev/kmsg`を警告として出す。
        # 書き込みを許すのではなく`/dev`ごと最小のものに差し替えて`/dev/kmsg`を無くす。
        # 無い時はコンテナの中と同じ扱いになり、journaldはデバッグのログしか出さない。
        # namespaceのjournaldは`/dev/kmsg`を読まず、自分のログも既定のjournalへ送るので、
        # 開けなくても失うものは無い。
        "systemd-journald@".serviceConfig.PrivateDevices = true;
      };

    assertions = [
      {
        assertion = duplicated == [ ];
        message = "machine-log: コンテナとmicroVMで名前が重なっているので、名前からログの場所を決められません: ${lib.concatStringsSep ", " duplicated}";
      }
    ];
  };
}
