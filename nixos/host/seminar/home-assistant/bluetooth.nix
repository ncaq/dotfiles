/**
  コンテナの中のHome Assistantから、ホストのBluetoothアダプタを使えるようにする。

  カーネルは、ホストのネットワーク名前空間の外でBluetoothのソケットを作らせない。
  なのでアダプタはホストのBlueZに任せて、
  Home Assistantはホストのシステムバス越しにBlueZを操作する。
  Home Assistantの使うhabluetoothは、ソケットが使えなければD-Busだけで動く。
  使えなくなるのは、固まったアダプタの自動の復旧などに限られる。

  コンテナからホストのシステムバスに繋ぐと、
  ホストからは`pick`でずらした無権限のUIDに見えるので、
  ホストの一般ユーザでもできることしかできない。
  ただしBlueZは一般ユーザの命令も受け付ける。
*/
_:
let
  # コンテナ自身のシステムバスの`/run/dbus`とは別の場所で見せる。
  hostDbusDir = "/run/host-dbus";
in
{
  containers.hass = {
    # ソケットではなくディレクトリごと渡すので、
    # ホストのD-Busがソケットを作り直しても同じパスで届く。
    bindMounts.${hostDbusDir} = {
      hostPath = "/run/dbus";
      isReadOnly = true;
    };
    config =
      { lib, ... }:
      {
        services.home-assistant.extraComponents = [
          "bluetooth"
          "switchbot"
        ];

        systemd.services.home-assistant = {
          environment = {
            # ホストのバスへ向けるのはHome Assistantだけにして、
            # コンテナのsystemdなどはコンテナ自身のバスを使い続ける。
            DBUS_SYSTEM_BUS_ADDRESS = "unix:path=${hostDbusDir}/system_bus_socket";
            # `package.nix`の`bluetooth-adapters`へのパッチと同じことを、bleakにさせる。
            # `-1`はdbus-fastの`UID_NOT_SPECIFIED`で、UIDを名乗らない指定になる。
            BLEAK_DBUS_AUTH_UID = "-1";
          };
          # nixpkgsのモジュールはBluetoothのソケットのために`CAP_NET_ADMIN`と`CAP_NET_RAW`を渡す。
          # `CAP_NET_RAW`は、`default_config`に含まれる`dhcp`の統合が、
          # DHCPのパケットを監視して機器を見付けるためのものでもある。
          # Bluetoothのソケットも、監視に使う`AF_PACKET`のソケットも、
          # コンテナの中ではどのみち使えない(`nixos/container/hardening.nix`)。
          # コンテナの中のfirewallを書き換えられる権限だけが残るので外す。
          serviceConfig = {
            AmbientCapabilities = lib.mkForce [ "" ];
            CapabilityBoundingSet = lib.mkForce [ "" ];
          };
        };

        # LANの機器と直に話すので、乗っ取られた時に、
        # ホストのBluetoothのアダプタまで操作されないようにする。
        systemd.services.matterjs-server.serviceConfig.InaccessiblePaths = [ hostDbusDir ];

        # nixpkgsのモジュールはBluetoothの統合を使うとBlueZも有効にするが、
        # コンテナの中のBlueZはアダプタに触れられない。
        hardware.bluetooth.enable = lib.mkForce false;
      };
  };
}
