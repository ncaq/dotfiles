# creepのWiFiのQualcomm QCNFA765(WCN6855 hw2.1)は、
# linux-firmware 20261224のamss.bin(WLAN.HSP.1.1-03125-QCAHSPSWPL_V1_V2_SILICONZ_LITE-3.6510.45)だと、
# `mhi mhi0: Device failed to enter MHI Ready`でath11kのprobeが失敗してWiFiが使えません。
# 上流のrevertがまだ取り込まれていないので、
# amss.binだけを動作する3.6510.41に固定します。
# 上流のlinux-firmwareかnixpkgsが直したら、このファイルごと消します。
# https://gitlab.com/kernel-firmware/linux-firmware/-/merge_requests/1485
# https://github.com/NixOS/nixpkgs/issues/608412
#
# 一度新しいファームウェアで失敗したチップは、
# 再起動で古いファームウェアに戻しても状態が残って失敗し続けるので、
# 切り替えた後は電源を切ってから起動します。
{ lib, pkgs, ... }:
let
  amss = pkgs.fetchurl {
    url = "https://gitlab.com/kernel-firmware/linux-firmware/-/raw/20261124/ath11k/WCN6855/hw2.0/amss.bin";
    hash = "sha256-4Ssj3cS40tKhCmUaXW/c0A9g/K6ITSz12tF2JyEfzf0=";
  };
in
{
  # linux-firmware全体をoverlayで古くすると、
  # 他のファームウェアまで古くなり、
  # 全体の再ビルドと再圧縮も走るので、
  # このファイルだけを持つパッケージを先頭に置いて優先させます。
  hardware.firmware = lib.mkBefore [
    # linux-firmwareの`hw2.1/amss.bin`はパッケージの中で`hw2.0`を指すシンボリックリンクなので、
    # `hw2.0`を上書きしても`hw2.1`には効きません。
    # カーネルが読む`hw2.1`に直接置きます。
    (pkgs.runCommand "wcn6855-hw2.1-amss-3.6510.41" { } ''
      install -Dm444 ${amss} $out/lib/firmware/ath11k/WCN6855/hw2.1/amss.bin
    '')
  ];
}
