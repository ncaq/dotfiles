# avahiを動かすホストに共通の、mDNSで名前を引く側の設定。
#
# avahiを動かすかと、何を広告するかは、動かす側がそれぞれ決める。
# 実機のホストだけでなく、NixOS Containerのゲストとして動くynspiseも、
# 広告せずに名前を引くためにavahiを動かす(`nixos/host/ynspise/avahi.nix`)。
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
    startLimitBurst = 10;
    startLimitIntervalSec = 30;
    serviceConfig.RestartSec = "5s";
  };
}
