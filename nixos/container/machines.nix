/**
  全てのコンテナを、種類を問わずに扱う一覧(`nixos/isolate/machines.nix`)へ登録する。
  ログを受けるソケットの登録は、繋ぎ方と一緒に`log.nix`が行う。
*/
{ lib, config, ... }:
{
  local.machines = lib.mapAttrs (_: c: {
    # アドレスを持たないコンテナ(postgresqlなど)はそもそも転送されるパケットを出せない。
    # IPv6だけを持つコンテナもあるので、どちらかを持っていれば対象にする。
    networked = c.localAddress != null || c.localAddress6 != null;
    interface = c.local.hostInterface;
  }) config.containers;

  networking.nat.internalInterfaces = lib.mkIf (config.containers != { }) [
    "ve-*" # container veth interfaces
  ];
}
