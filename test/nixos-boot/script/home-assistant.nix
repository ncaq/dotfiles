# Home Assistantのコンテナ(`nixos/host/seminar/home-assistant`)が、
# 実機と同じ`pick`のユーザ名前空間と専用のネットワークの中で、
# ホストのBlueZと自宅LANとCaddyへ繋がる形になっていることを確認します。
#
# テストVMにはBluetoothのアダプタもMatterの機器も無いので、
# ホストのシステムバスの認証を通ることと、LANのインタフェースが使えることまでを見ます。
{
  lib,
  pkgs,
  config,
  ...
}:
let
  hass = config.containers.hass.config;
  python = hass.services.home-assistant.finalPackage.python3Packages.python.withPackages (ps: [
    ps.bleak
    ps.bluetooth-adapters
  ]);
  inherit (hass.systemd.services.home-assistant) environment;
in
if !(config.containers ? hass) then
  null
else
  {
    curl = lib.getExe pkgs.curl;
    ip = lib.getExe' pkgs.iproute2 "ip";
    nc = lib.getExe pkgs.netcat-openbsd;
    ping = lib.getExe' pkgs.iputils "ping";
    container_address = config.machineAddresses.hass.guest6;
    inherit (config.local.homeAssistant) port;
    matter_port = hass.services.matterjs-server.port;
    # 差し替えた名前は`../vm/home-assistant.nix`にあります。
    guest_lan_interface = "mv-testlan";
    lan_peer = "testlanpeer";
    dbus_probe = "${lib.getExe' python "python3"} ${./home-assistant.dbus-probe.py}";
    # 実際のユニットが使う値で確かめます。
    dbus_environment = {
      inherit (environment) DBUS_SYSTEM_BUS_ADDRESS BLEAK_DBUS_AUTH_UID;
    };
  }
