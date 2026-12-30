# ホストの全てのアドレスで待ち受けてコンテナへ中継するポートへ、
# LANからは繋がらず、tailnetからは繋がることを、実機のファイアウォールで確認します。
# forgejoのsshやsambaのように、
# 待ち受けは全てのアドレスで行って、繋いでよい相手はfirewallで絞っています。
# 許可がLANのインタフェースへ広がったり、インタフェースの条件が外れたりしても、
# 評価とブートは通ったまま退行します。
# LANにも開けるものは下の`lanPorts`に書き、LANの許可した送信元からだけ繋がることを確認します。
#
# 規則の書き方(範囲や集合)に依らずに確かめるため、
# 実機のルールセットをそのまま読み込んだマシンへ、実際にTCPで繋ぎます。
#
# 対象のポートは書き並べずに、
# `systemd-socket-proxyd`で中継するsocketのうち、loopbackとUnixソケット以外で待ち受けるものから集めます。
# ポートだけの書き方も、`[::]:2222`のようにワイルドカードのアドレスを明示した書き方も対象に入ります。
# `nixos/container/socket-activation.nix`の中継はloopbackで待ち受けるので対象になりません。
{
  lib,
  localLib,
  testers,
  seminar,
}:
let
  inherit (seminar) pkgs config;
  isProxy =
    name: _:
    lib.hasInfix "systemd-socket-proxyd" (
      config.systemd.services.${name}.serviceConfig.ExecStart or ""
    );
  isLocal =
    listen:
    lib.any (prefix: lib.hasPrefix prefix listen) [
      "[::1]:"
      "127."
      "/"
    ];
  # 待ち受けるアドレスは見ないので、最後の`:`より後ろのポート番号だけを取ります。
  portOf = listen: lib.toInt (lib.last (lib.splitString ":" listen));
  proxyPorts = map portOf (
    lib.filter (listen: !isLocal listen) (
      lib.concatMap (socket: socket.listenStreams) (
        lib.attrValues (lib.filterAttrs isProxy config.systemd.sockets)
      )
    )
  );
  # LANからも繋がるポート。sshは中継しませんが、LANから繋がることの対照に使います。
  lanPorts = [
    (lib.head config.local.ssh.firewallRule.allowedTCPPorts)
    config.local.fasterWhisper.port
  ];
  tailnetOnlyPorts = lib.subtractLists lanPorts proxyPorts;

  lanInterface = config.local.lan.interface;
  tailscaleInterface = config.services.tailscale.interfaceName;
  vlans = {
    lan = 1;
    tailnet = 2;
  };
in
assert lib.assertMsg (tailnetOnlyPorts != [ ]) "ホストの全てのアドレスで待ち受けて、tailnetからだけ中継するポートがありません";
testers.runNixOSTest {
  name = "tailnet-only-proxy";
  extraPythonPackages = localLib.nixosTestScript.supportPackages;

  containers = {
    machine = {
      virtualisation.interfaces = {
        ${lanInterface}.vlan = vlans.lan;
        ${tailscaleInterface}.vlan = vlans.tailnet;
      };
      networking = {
        # 実機のルールセットを読み込むので、このマシンの構成からは組み立てません。
        firewall.enable = false;
        nftables = {
          enable = true;
          tables.nixos-fw = { inherit (config.networking.nftables.tables.nixos-fw) family content; };
        };
      };
      # 中継先のコンテナの代わりに、同じポートで待ち受けるだけのユニットです。
      systemd = {
        sockets.listen = {
          wantedBy = [ "sockets.target" ];
          listenStreams = map toString (tailnetOnlyPorts ++ lanPorts);
        };
        services.listen.serviceConfig.ExecStart = "${lib.getExe' pkgs.coreutils "sleep"} infinity";
      };
    };
  }
  // lib.mapAttrs (_: vlan: { virtualisation.interfaces.peer = { inherit vlan; }; }) vlans;

  testScript = localLib.nixosTestScript.fromFile ./tailnet-only-proxy.test.py {
    symbols = [
      "machine"
      "lan"
      "tailnet"
    ];
    args = {
      lan_interface = lanInterface;
      lan_allowed_networks = [
        config.local.lan.ipv4Subnet
        # リンクローカルは、自動で付くアドレスが決まった値にならないので、決まったアドレスを足します。
        "fe80::/64"
      ];
      tailscale_interface = tailscaleInterface;
      tailnet_networks = [
        config.local.tailscale.ipv4Range
        config.local.tailscale.ipv6Range
      ];
      lan_ports = lanPorts;
      rejected_ports = [ config.local.fasterWhisper.port ];
      tailnet_only_ports = tailnetOnlyPorts;
    };
  };
}
