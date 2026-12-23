# Tailscale Serviceを公開するホストで、Serveの転送先がホストのIPv6のloopbackで待ち受けているかを確認します。
# 既定ではServeは`[::1]`へ転送するので、127.0.0.1だけで待ち受けていても繋がりません。
# 転送先はsocket activationのproxyだったり常時起動のCaddyのvhostだったりしますが、
# どちらもwants関係で引き込まれるだけなので、
# ポートの衝突やbindの書き間違いで上がらなくてもboot自体は成功してしまいます。
# 名前は引けるのに接続だけができない状態になり、
# tailnet経由でアクセスして初めて気付く壊れ方をします。
#
# HTTPSリダイレクタの振る舞いは、モジュールのテスト(`nixos/core/tailscale-serve.test.nix`)で見ています。
{ lib, config, ... }:
let
  # ホストごとの分岐を書かずに済むように、実際の設定から転送先のポートを集めます。
  #
  # `address`でprivateNetworkのコンテナへ直接転送するServiceは、ここでは見ません。
  # 転送先はコンテナのネットワーク名前空間で待ち受けるので、ホストの`ss`には現れません。
  # そのようなコンテナはsopsの秘密を受け取ることが多く、
  # テストVMでは`secret-dependents.nix`が起動の対象から外すので、そもそも待ち受けが居ません。
  ports = map (serveCfg: serveCfg.port) (
    lib.filter (serveCfg: serveCfg.address == "::1") (
      lib.attrValues config.local.tailscaleServe.services
    )
  );
in
if ports == [ ] then null else { inherit ports; }
