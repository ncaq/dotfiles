# ホストの全てのアドレスで待ち受けてコンテナへ中継するポートが、
# inputのfirewallでtailnetのインタフェースからだけ許可されていることを確認します。
# forgejoのsshやsambaのように、
# 待ち受けは全てのアドレスで行って、繋いでよい相手はfirewallで絞っています。
# 許可がLANのインタフェースへ広がったり、インタフェースの条件が外れたりしても、
# 評価とブートは通ったまま退行します。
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
  ports = lib.concatLists (
    lib.mapAttrsToList (_: socket: map portOf (lib.filter (s: !isLocal s) socket.listenStreams)) (
      lib.filterAttrs isProxy config.systemd.sockets
    )
  );
in
if ports == [ ] then
  null
else
  {
    nft = lib.getExe' pkgs.nftables "nft";
    tailscale_interface = config.services.tailscale.interfaceName;
    ports = lib.unique ports;
  }
