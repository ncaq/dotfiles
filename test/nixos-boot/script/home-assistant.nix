# Home Assistantのコンテナが、実機と同じ`pick`のユーザ名前空間と専用のネットワークの中で、
# ホストのBlueZと自宅LANへ繋がる形になっていることを確認します。
#
# ここで見るのは、コンテナの外枠とホストが揃わないと決まらないものだけです。
# コンテナの中の振る舞いは、`nixos/host/seminar/home-assistant`の`.test.nix`が、
# 同じ構成をホスト無しで動かして見ています。
#
# テストVMにはBluetoothのアダプタが無いので、ホストのシステムバスの認証を通ることまでを見ます。
{ lib, config, ... }:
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
    address = config.machineAddresses.hass.guest6;
    inherit (config.local.homeAssistant) port;
    # 差し替えた名前は`../vm/home-assistant.nix`にあります。
    guest_lan_interface = "mv-testlan";
    # Home AssistantのPythonの環境で、コンテナの中のユーザとして動かす必要があるので、
    # テストスクリプトの中の関数にはできません。
    dbus_probe = "${lib.getExe' python "python3"} ${./home-assistant.dbus-probe.py}";
    # 実際のユニットが使う値で確かめます。
    dbus_environment = {
      inherit (environment) DBUS_SYSTEM_BUS_ADDRESS BLEAK_DBUS_AUTH_UID;
    };
  }
