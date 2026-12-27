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
{ pkgs-unstable, ... }:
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
        services.home-assistant = {
          # 上流は毎月新しい版を出して、前の月の版を直し続けない。
          # nixpkgsのメンテナもstableのチャンネルでの利用を勧めていないので、unstableから取る。
          package =
            (pkgs-unstable.home-assistant.override {
              packageOverrides = _final: prev: {
                bluetooth-adapters = prev.bluetooth-adapters.overridePythonAttrs (old: {
                  # D-Busの認証で自分のUIDを名乗らずに、
                  # カーネルがソケットの相手として伝えるUIDをサーバに使わせる。
                  # 名乗るのはコンテナの中のUIDで、ホストから見えるUIDとは違うので拒否される。
                  patches = (old.patches or [ ]) ++ [ ./bluetooth-adapters-peer-uid.patch ];
                });
                # `switchbot_cloud`の統合が使う。
                # 上流は`pycryptodome`の4未満を求めるが、nixpkgsには4系しか無く、
                # バージョンの検査でビルドが失敗する。
                # 使っているのはAESの復号だけで、4系でも上流のテストが通る。
                switchbot-api = prev.switchbot-api.overridePythonAttrs {
                  pythonRelaxDeps = [ "pycryptodome" ];
                };
              };
            }).overrideAttrs
              {
                # nixpkgsのモジュールの既定のパッケージと同じ。
                # 全ての統合のテストは長くかかる。
                doInstallCheck = false;
              };
          extraComponents = [
            "bluetooth"
            "switchbot"
          ];
        };

        systemd.services.home-assistant = {
          environment = {
            # ホストのバスへ向けるのはHome Assistantだけにして、
            # コンテナのsystemdなどはコンテナ自身のバスを使い続ける。
            DBUS_SYSTEM_BUS_ADDRESS = "unix:path=${hostDbusDir}/system_bus_socket";
            # 上のパッチと同じことをbleakにさせる。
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
