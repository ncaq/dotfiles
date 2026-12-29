/**
  実機のHome Assistantのコンテナの中身を、ホストをブートせずに動かすNixOS Testを作る関数。

  マシンは3つで、どのテストでも同じ名前と役割になる。

  - `hass`: 実機のコンテナの中と同じ構成
  - `host`: ホストの側。コンテナとvethで繋がっていて、cloudflaredの代わりにHome Assistantへ繋ぐ
  - `lan`: 自宅LANの機器の側。コンテナのmacvlanと同じLANに居る

  実機でnspawnとホストが用意するインタフェースとアドレスとディレクトリは、ここで代わりに用意する。
  コンテナの外枠が決めるユーザ名前空間とbind mountはここには無いので、
  ホストのD-Busの認証のようにそれが要るものは、ブートテストの`home-assistant`が見る。
*/
{
  lib,
  localLib,
  testers,
  seminar,
}:
let
  inherit (seminar) config;
  address = config.machineAddresses.hass;
  inherit (config.local.homeAssistant) lanInterface;
  # nspawnがコンテナの中のmacvlanに付ける名前。
  guestLanInterface = localLib.nspawnIfname "mv-${lanInterface}";
  # `host`と`lan`のマシンの、`hass`へ繋がるインタフェース。
  peerInterface = "peer";

  vlans = {
    veth = 1;
    lan = 2;
  };

  # 起動した時に付けるアドレスで、DADを待たずに使えるようにする。
  toAddress = Address: {
    inherit Address;
    DuplicateAddressDetection = "none";
  };

  # `hass`の相手をするマシン。
  # 見たいのは`hass`の側のfirewallなので、こちらのfirewallは切る。
  mkPeer = vlan: network: {
    virtualisation.interfaces.${peerInterface}.vlan = vlan;
    networking.firewall.enable = false;
    services.resolved.enable = false;
    systemd.network = {
      enable = true;
      wait-online.enable = false;
      networks."10-${peerInterface}" = network // {
        matchConfig.Name = peerInterface;
      };
    };
  };
in
{
  inherit address guestLanInterface peerInterface;

  hass = config.containers.hass.config;

  /**
    自宅LANのIPv4アドレスを、最後の番号から作る。
  */
  lanAddress4 = number: "${lib.removeSuffix "0/24" config.local.lan.ipv4Subnet}${toString number}";

  /**
    引数:
      - `name`: テストの名前
      - `script`: テストスクリプトのファイル
      - `symbols`: テストスクリプトが受け取るマシン。
        test driverは最初に操作した時にマシンを起動するので、受け取らないマシンは起動しない。
        `hass`は他のマシンから繋がれるだけでは起動しないので、`hass.start()`で起動する
      - `args`: テストスクリプトへ渡す引数
      - `hassModule`と`lanModule`: それぞれのマシンに足す構成
  */
  runTest =
    {
      name,
      script,
      symbols ? [
        "hass"
        "lan"
      ],
      args,
      hassModule ? { },
      lanModule ? { },
    }:
    testers.runNixOSTest {
      name = "home-assistant-${name}";
      extraPythonPackages = localLib.nixosTestScript.supportPackages;

      # コンテナの定義が`nixpkgs.pkgs`でホストの`pkgs`を渡しているので、書き込めるようにする。
      node.pkgsReadOnly = false;
      # 他のマシンもnixpkgsを読み込み直さずに、同じ`pkgs`を使う。
      defaults.nixpkgs.pkgs = lib.mkDefault seminar.pkgs;

      containers = {
        hass = {
          imports = localLib.containerDefinitions seminar "hass" ++ [ hassModule ];
          virtualisation.interfaces = {
            eth0.vlan = vlans.veth;
            ${guestLanInterface}.vlan = vlans.lan;
          };
          systemd = {
            # 実機ではnixpkgsのコンテナの起動スクリプトが、同じアドレスと経路を設定する。
            # 経路の優先度も同じになる。
            network.networks."10-veth" = {
              matchConfig.Name = "eth0";
              addresses = [ (toAddress "${address.guest6}/128") ];
              routes = [
                { Destination = "${address.host6}/128"; }
                { Gateway = address.host6; }
              ];
            };
            # 実機ではホストが用意してbind mountで渡すディレクトリ。
            tmpfiles.rules =
              lib.filter (lib.hasSuffix " hass hass -") config.systemd.tmpfiles.rules
              ++ lib.mapAttrsToList (
                _: mount: "d ${mount.mountPoint} 0755 root root -"
              ) config.containers.hass.bindMounts;
          };
        };

        host = mkPeer vlans.veth {
          addresses = [ (toAddress "${address.host6}/128") ];
          routes = [ { Destination = "${address.guest6}/128"; } ];
        };

        lan.imports = [
          (mkPeer vlans.lan {
            # テストが流す偽のルータの広告を、コンテナだけに受け取らせる。
            networkConfig.IPv6AcceptRA = false;
          })
          lanModule
        ];
      };

      testScript = localLib.nixosTestScript.fromFile script { inherit symbols args; };
    };
}
