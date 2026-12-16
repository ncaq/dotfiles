# Tailscale Serviceを公開するホストで、Serveの転送先がホストのIPv6のloopbackで待ち受けているかを確認します。
# 既定ではServeは`[::1]`へ転送するので、127.0.0.1だけで待ち受けていても繋がりません。
# 転送先はsocket activationのproxyだったり常時起動のCaddyのvhostだったりしますが、
# どちらもwants関係で引き込まれるだけなので、
# ポートの衝突やbindの書き間違いで上がらなくてもboot自体は成功してしまいます。
# 名前は引けるのに接続だけができない状態になり、
# tailnet経由でアクセスして初めて気付く壊れ方をします。
# ホストごとの分岐を書かずに済むように、実際の設定から転送先のポートを集めます。
#
# HTTPSリダイレクタの振る舞いは、モジュールのテスト(`nixos/core/tailscale-serve.test.nix`)で見ています。
#
# 判定に`wait_for_open_port`を使わないのは、
# あれがTCP接続で確かめるためです。
# 転送先がsocket activationのproxyだと接続がそのまま起動の引き金になり、
# テストVMの中でコンテナが起き上がってしまいます。
# 接続せずに待ち受けだけを見たいので`ss`で確かめます。
#
# `address`でprivateNetworkのコンテナへ直接転送するServiceは、ここでは見ません。
# 転送先はコンテナのネットワーク名前空間で待ち受けるので、ホストの`ss`には現れません。
# そのようなコンテナはsopsの秘密を受け取ることが多く、
# テストVMでは`secret-dependents.nix`が起動の対象から外すので、そもそも待ち受けが居ません。
{ lib, config, ... }:
let
  ports = map (serveCfg: serveCfg.port) (
    lib.filter (serveCfg: serveCfg.address == "::1") (
      lib.attrValues config.local.tailscaleServe.services
    )
  );
in
if ports == [ ] then null else { inherit ports; }
