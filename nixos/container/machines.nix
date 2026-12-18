/**
  全てのコンテナを、種類を問わずに扱う一覧(`nixos/isolate/machines.nix`)へ登録する。
  出口の制限やログの受け取りは、`nixos/isolate`がこの一覧を読んで行う。
  ログを受けるソケットの登録は、繋ぎ方と一緒に`log.nix`が行う。

  ホスト側のvethを、NATモジュールが転送を通すインタフェースにも入れる。
*/
{ lib, config, ... }:
{
  local.machines = lib.mapAttrs (_: c: {
    # アドレスを持たないコンテナ(postgresqlなど)はそもそも転送されるパケットを出せない。
    # IPv6だけを持つコンテナもあるので、どちらかを持っていれば対象にする。
    networked = c.localAddress != null || c.localAddress6 != null;
    interface = c.local.hostInterface;
  }) config.containers;

  networking = lib.mkIf (config.containers != { }) {
    nat.internalInterfaces = [ "ve-*" ]; # container veth interfaces
    # NetworkManagerがコンテナのvethを管理しようとして競合するのを防ぐ。
    networkmanager.unmanaged = [ "interface-name:ve-*" ];
  };
}
