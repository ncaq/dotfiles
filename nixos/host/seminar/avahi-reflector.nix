/**
  自宅LANとynspiseのvethの間で、avahiにmDNSを中継させる。

  ynspiseの中から自宅LANの機器の`.local`の名前を引くため(`nixos/host/ynspise/avahi.nix`)。
  mDNSはリンクの外へ出ないマルチキャストなので、
  LANの広告も応答もそのままではvethの先に届かない。
  中継はavahiが受けて投げ直すもので、転送ではないので、
  出口の制限(`nixos/isolate/machine-egress.nix`)のforwardチェインは通らない。
  中継で見えるようになるのはLANの機器の名前とアドレスで、
  ynspiseには元から自宅LANへの出口を許しているので、新しく開く範囲はほとんど無い。
*/
{ config, ... }:
{
  services.avahi.settings = {
    # 中継はavahiが使う全てのインタフェースの間で行われるので、
    # 使うインタフェースをLANとynspiseのvethだけに絞る。
    # 他のコンテナやmicroVMや、マルチキャストを通さないtailnetには、元から広告する意味が無い。
    server.allow-interfaces = [
      config.local.lan.interface
      config.local.machineEgress.ynspise.interface
    ];
    reflector.enable-reflector = true;
  };
}
