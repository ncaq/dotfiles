# コンテナを起動するproxyのsocketと、Tailscale Serviceの転送先が、
# ホストのloopbackで実際に待ち受けていることを確認します。
#
# どちらもwants関係で引き込まれるだけなので、
# 他のユニットとポートが衝突したりbindに失敗したりしても、評価とブートは通ります。
# 名前は引けるのに接続だけができない状態になり、繋いで初めて気付く壊れ方をします。
#
# proxyの待ち受けと中継は`nixos/container/socket-activation.test.nix`が、
# Serviceの登録とリダイレクタは`nixos/core/tailscale-serve.test.nix`が見ています。
{ lib, config, ... }:
let
  # オプションはコンテナの層を読み込んだホストにしかありません。
  proxies = lib.filterAttrs (_: c: (c.local.socketActivation or null) != null) config.containers;
  proxyListens = lib.concatMap (name: config.systemd.sockets."${name}-proxy".listenStreams) (
    lib.attrNames proxies
  );
  # `address`でprivateNetworkのコンテナへ直接転送するServiceは見ません。
  # 転送先はコンテナのネットワーク名前空間で待ち受けるので、ホストの`ss`には現れません。
  serveListens = map (service: "[::1]:${toString service.port}") (
    lib.filter (service: service.address == "::1") (lib.attrValues config.local.tailscaleServe.services)
  );
  listens = lib.unique (proxyListens ++ serveListens);
in
if listens == [ ] then null else { inherit listens; }
