/**
  ホストの鍵の持ち主(holder)の名前をホスト名にして、
  そのホストのhome-managerにも同じ名前を渡す。
  オプションの意味は`key/holder-module.nix`に書いている。
*/
{ config, lib, ... }:
{
  local.keyHolder.name = lib.mkDefault config.networking.hostName;

  home-manager.sharedModules = [
    { local.keyHolder.name = lib.mkDefault config.local.keyHolder.name; }
  ];
}
