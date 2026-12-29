# 全てのmicroVMの中のjournalを、vsockでホストへ送らせます。
# 送り方と理由は`nixos/isolate/journal-forward.nix`に書いています。
{
  lib,
  config,
  journalForward,
  ...
}:
let
  vmNames = lib.attrNames config.microvm.vms;

  # ホスト(CID 2)の決まったポートへ送らせます。
  #
  # ホストの受け手は、cloud-hypervisorがこの接続を繋ぐ先の、
  # VMの作業ディレクトリの`notify.vsock_<ポート>`で待ちます。
  # `notify.vsock`はmicrovm.nixがvsockのCIDを決めたVMに使う既定のソケットの名前で、
  # CIDが無いVMにはvsockのデバイスが無く送れないので、ここで確かめます。
  forwardJournal =
    { config, ... }:
    {
      imports = [ (journalForward.guestModule "vsock:2:${toString journalForward.vsockPort}") ];

      assertions = [
        {
          assertion =
            config.microvm.hypervisor == "cloud-hypervisor"
            && config.microvm.runner.cloud-hypervisor.supportsNotifySocket
            && !(lib.any (arg: arg == "--vsock") config.microvm.cloud-hypervisor.extraArgs);
          message = ''
            journalをホストへ送るには、cloud-hypervisorのmicroVMに`microvm.vsock.cid`でvsockを持たせてください。
            ホストの受け手はmicrovm.nixの既定の`notify.vsock`のソケットで待つので、
            `microvm.cloud-hypervisor.extraArgs`の`--vsock`でソケットを変えることもできません。
          '';
        }
      ];
    };

  # microVMのコンソールをシリアル(ttyS0)からvirtio-console(hvc0)へ移します。
  #
  # microvm.nixのcloud-hypervisorの既定は`--serial tty --console null`で、
  # コンソールはエミュレートされた8250 UARTです。
  # 1バイト書くごとにVMMへ抜けるので遅く、
  # カーネルとsystemdはコンソールへ同期的に書くため、
  # 出力の多い時にゲストの処理を詰まらせかねません。
  # virtio-consoleはまとめて渡せるので、その負担が小さくなります。
  #
  # cloud-hypervisorは標準入出力へ繋ぐ`tty`をシリアルとコンソールのどちらか一方にしか使えないので、
  # シリアルは切ります。
  # microvm.nixは`--serial`を渡されると`console=ttyS0`を付けなくなるので、
  # `console=hvc0`を自分で渡して`/dev/console`がhvc0を指すようにします。
  #
  # 代わりに、virtio-consoleのドライバが載る前のカーネルの出力はホストに出なくなります。
  # 載った後は溜まっていた分もまとめて出るので、
  # 失うのはドライバが載る前にカーネルが止まった時の出力だけです。
  virtioConsole = {
    microvm.cloud-hypervisor.extraArgs = [
      "--console"
      "tty"
      "--serial"
      "off"
    ];
    boot.kernelParams = [ "console=hvc0" ];
  };
in
{
  options.microvm.vms = lib.mkOption {
    type = lib.types.attrsOf (
      lib.types.submodule {
        config.extraModules = [
          forwardJournal
          virtioConsole
        ];
      }
    );
  };

  config = lib.mkIf (vmNames != [ ]) {
    # vsockのソケットの名前はmicrovm.nixの既定の`notify.vsock`で、
    # それに頼っていることは上の`forwardJournal`で確かめています。
    local.machines = lib.genAttrs vmNames (name: {
      logSocket = "${config.microvm.stateDir}/${name}/notify.vsock_${toString journalForward.vsockPort}";
    });

    # どちらも、submoduleやテンプレートのユニットへ足した定義と、各VMの定義の合成で決まります。
    # 外れても、VMは動き続けてログだけが静かに残らなくなるか、既定のjournalを押し出せるようになります。
    assertions = lib.concatMap (name: [
      {
        assertion =
          config.microvm.vms.${name}.config.config.services.journald.settings.Journal ? ForwardToSocket;
        message = "microvm.vms.${name}: 中のjournalをホストの受け手へ送る設定が入っていません";
      }
      {
        assertion = (config.systemd.services."microvm@${name}".serviceConfig.LogNamespace or null) == name;
        message = "microvm.vms.${name}: コンソールをjournalのnamespaceへ分けていません";
      }
    ]) vmNames;

    environment.etc = lib.genAttrs' vmNames (
      name:
      lib.nameValuePair "systemd/journald@${name}.conf" {
        text = ''
          [Journal]
          Storage=persistent
          SystemMaxUse=${journalForward.maxUse}
        '';
      }
    );

    systemd.services = {
      # namespaceのjournaldは`ForwardToKMsg=`が無効でも起動時に`/dev/kmsg`を書き込み用に開きますが、
      # 上流のユニットは`DevicePolicy=closed`で許していないので、
      # 起動のたびに`Failed to open /dev/kmsg`を警告として出します。
      # 書き込みを許すのではなく`/dev`ごと最小のものに差し替えて`/dev/kmsg`を無くします。
      # 無い時はコンテナの中と同じ扱いになり、journaldはデバッグのログしか出しません。
      # namespaceのjournaldは`/dev/kmsg`を読まず、自分のログも既定のjournalへ送るので、
      # 開けなくても失うものはありません。
      "systemd-journald@".serviceConfig.PrivateDevices = true;
    }
    // lib.genAttrs' vmNames (
      name:
      lib.nameValuePair "microvm@${name}" {
        # `microvm@`はテンプレートなので、このVMの分だけを追加の設定として重ねます。
        overrideStrategy = "asDropin";
        # コンソールにはカーネルの出力とブートの表示が流れます。
        # これらはマシンと同じ名前のjournalのnamespaceに入れて、
        # `journalctl --namespace`で読みます。
        # `machine-log`では読めません。
        # microVMのコンソールもゲストが好きに書ける経路なので、
        # 受け手をマシンごとに分けているのと同じ理由で、
        # VMごとのnamespaceへ分けて既定のjournalを押し出せないようにしています。
        serviceConfig.LogNamespace = name;
        # 最初のエントリから受けられるように、VMより先にソケットを用意します。
        wants = [ "machine-log-receiver@${name}.socket" ];
        after = [ "machine-log-receiver@${name}.socket" ];
      }
    );
  };
}
