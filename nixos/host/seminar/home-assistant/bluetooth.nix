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
        systemd.services.home-assistant = {
          environment = {
            # ホストのバスへ向けるのはHome Assistantだけにして、
            # コンテナのsystemdなどはコンテナ自身のバスを使い続ける。
            DBUS_SYSTEM_BUS_ADDRESS = "unix:path=${hostDbusDir}/system_bus_socket";
            # `package.nix`の`bluetooth-adapters`へのパッチと同じことを、bleakにさせる。
            # `-1`はdbus-fastの`UID_NOT_SPECIFIED`で、UIDを名乗らない指定になる。
            BLEAK_DBUS_AUTH_UID = "-1";
          };
          # nixpkgsのモジュールはBluetoothのソケットのために`CAP_NET_ADMIN`も渡すが、
          # ソケットはコンテナの中ではどのみち使えない。
          # コンテナの中のfirewallを書き換えられる権限だけが残るので外す。
          # `CAP_NET_RAW`は`dhcp.nix`の監視に要るので残す。
          serviceConfig = {
            AmbientCapabilities = lib.mkForce [ "CAP_NET_RAW" ];
            CapabilityBoundingSet = lib.mkForce [ "CAP_NET_RAW" ];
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
