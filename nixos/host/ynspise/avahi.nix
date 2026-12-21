/**
  自宅LANの機器の`.local`の名前を、mDNSで引けるようにする。

  vethの先に居るのはseminarだけで、LANのマルチキャストはそのままでは届かない。
  seminarのavahiが、LANとこのコンテナのvethの間でmDNSを中継する(`nixos/host/seminar/avahi-reflector.nix`)。
  引いたアドレスへは、自宅LANへの出口を許しているので繋げる(`nixos/host/seminar/ynspise.nix`)。

  広告はnixpkgsの既定のまま無効にして、引くだけにする。
  広告するとseminarの中継でLANへ届き、
  LANからは届かないvethのアドレスをynspiseの名前として答えてしまう。
  名前を引く側の設定は`nixos/core/avahi.nix`にある。
*/
{
  services.avahi.enable = true;
}
