# ホストの全てのアドレスで待ち受けてコンテナへ中継するポートへ、
# LANからは繋がらず、tailnetからは繋がることを確認します。
# forgejoのsshやsambaのように、
# 待ち受けは全てのアドレスで行って、繋いでよい相手はfirewallで絞っています。
# 許可がLANのインタフェースへ広がったり、インタフェースの条件が外れたりしても、
# 評価とブートは通ったまま退行します。
#
# 規則の書き方(範囲や集合)に依らずに確かめるため、
# `nft list`の出力は読まずに、テストVMの中で実際にTCPで繋ぎます。
# nftablesのルールセットに対してパケットが通るかをオフラインで判定するツールは無いので、
# カーネルのnetfilterのselftestと同じく、netnsとvethで送信元を作ります。
#
# 対象のポートは書き並べずに、
# `systemd-socket-proxyd`で中継するsocketのうち、loopbackとUnixソケット以外で待ち受けるものから集めます。
# ポートだけの書き方も、`[::]:2222`のようにワイルドカードのアドレスを明示した書き方も対象に入ります。
# `nixos/container/socket-activation.nix`の中継はloopbackで待ち受けるので対象になりません。
{
  lib,
  pkgs,
  config,
  ...
}:
let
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
  # `.py`へはポート番号だけを渡すので、最後の`:`より後ろを取ります。
  portOf = listen: lib.last (lib.splitString ":" listen);
  targets = lib.concatLists (
    lib.mapAttrsToList (
      name: socket:
      map (listen: {
        socket = "${name}.socket";
        port = portOf listen;
      }) (lib.filter (s: !isLocal s) socket.listenStreams)
    ) (lib.filterAttrs isProxy config.systemd.sockets)
  );
in
if targets == [ ] then
  null
else
  {
    ip = lib.getExe' pkgs.iproute2 "ip";
    nc = lib.getExe pkgs.netcat-openbsd;
    lan_interface = config.local.lan.interface;
    lan_ipv4_subnet = config.local.lan.ipv4Subnet;
    tailscale_interface = config.services.tailscale.interfaceName;
    tailscale_ipv4_range = config.local.tailscale.ipv4Range;
    tailscale_ipv6_range = config.local.tailscale.ipv6Range;
    # LANから繋がることの対照に使う、sshのポート。
    lan_allowed_port = toString (lib.head config.local.ssh.firewallRule.allowedTCPPorts);
    inherit targets;
  }
