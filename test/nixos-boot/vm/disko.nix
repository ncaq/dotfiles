# VMではvirtualisationモジュールがファイルシステムを管理します。
{ lib, ... }:
{
  disko.devices = lib.mkForce { };
}
