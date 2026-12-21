# avahiを動かすホストに共通の、mDNSで名前を引く側の設定。
#
# avahiを動かすかと、何を広告するかは、動かす側がそれぞれ決める。
# 実機のホストは`nixos/hardware/avahi.nix`で、自分も広告する。
# ynspiseは`nixos/host/ynspise/avahi.nix`で、広告せずに引くだけにする。
# どちらでも名前の引き方は同じなので、全てのホストが読む`core/`に置く。
{ lib, config, ... }:
lib.mkIf config.services.avahi.enable {
  services = {
    # `.local`の名前をNSSからavahiで引く。
    avahi = {
      nssmdns4 = true;
      nssmdns6 = true;
    };
    # systemd-resolvedのmDNSレスポンダを無効化してavahiにmDNSを一本化する。
    # 両者が同じホスト名を広告するとavahiがself-conflictを起こし、
    # `Host name conflict, retrying with hostname-N`で名前末尾の数字が増え続ける。
    # Debian trixieの、
    # [TC decision on avahi vs systemd-resolved - #1091864](https://lists.debian.org/debian-ctte/2025/02/msg00019.html)や、
    # Fedora(`-Ddefault-mdns=no`ビルド)が同等の対処をしており、
    # avahi-daemonを主のmDNS実装とする運用が業界標準。
    resolved.settings.Resolve.MulticastDNS = "no";
  };

  # nscdのsystemd再起動制限を緩和。
  # 起動時にavahiがネットワーク変更のたびにnscdを再起動させるため。
  systemd.services.nscd = {
    # 再起動試行回数を増やす。
    startLimitBurst = 10;
    startLimitIntervalSec = 30;
    # 再起動間隔を延長。
    serviceConfig.RestartSec = "5s";
  };
}
