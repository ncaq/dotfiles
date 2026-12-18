# 全てのmicroVMを、種類を問わずに扱う一覧(`nixos/isolate/machines.nix`)へ登録します。
# 出口の制限やログの受け取りは、`nixos/isolate`がこの一覧を読んで行います。
# ログを受けるソケットの登録は、繋ぎ方と一緒に`log.nix`が行います。
#
# ホスト側のTAPを、NATモジュールが転送を通すインタフェースにも入れます。
{ lib, config, ... }:
{
  local.machines = lib.mapAttrs (_: _: {
    # 全てのmicroVMがTAPでネットワークを持ちます。
    networked = true;
    # TAPの名前は個々のmicroVMの定義が`microvm.interfaces`で決めているので、
    # `local.machineEgress.<name>.interface`で同じ値を明示させます。
    interface = null;
  }) config.microvm.vms;

  networking.nat.internalInterfaces = lib.mkIf (config.microvm.vms != { }) [
    "vm-*" # microVM TAP interfaces
  ];
}
