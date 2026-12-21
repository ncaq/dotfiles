# 物理的なLANに繋がっている実機のホストで、mDNSで自分を広告して、LANの機器の名前を引く。
# 名前を引く側の設定は`nixos/core/avahi.nix`にある。
{
  services.avahi = {
    enable = true;
    settings.publish = {
      disable-publishing = false;
      disable-user-service-publishing = false;
      publish-addresses = true;
      publish-domain = true;
      publish-hinfo = true;
      publish-workstation = true;
    };
  };
}
