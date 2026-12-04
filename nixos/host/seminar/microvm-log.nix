# 全てのmicroVMの中のjournalを、vsockでホストへ送らせます。
# 送り方と理由は`nixos/native-linux/journal-forward.nix`に、
# ホストでの受け方と読み方は`nixos/native-linux/machine-log.nix`に書いています。
#
# コンテナの分と別のファイルにしているのは、
# `microvm.vms`のオプションがmicroVMのホストモジュールを取り込んだホストにしか無いためです。
{ lib, journalForward, ... }:
let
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
}
