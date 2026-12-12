# テストVMはtailnetの認証ができないので、Tailscaleを前提にするものを止めます。
#
# ユニットは`../tailscale-dependents.nix`が`tailscaled.service`から推移的に集めて、
# `../default.nix`が無効化します。
# ここではユニットではないので集められないものだけを止めます。
{ lib, options, ... }:
{
  # ホスト限定オプションなので分岐して無効化。
  # NetworkManagerのdispatcherのスクリプトで、
  # ネットワークが変わるたびに`tailscale`コマンドでexit nodeを切り替えようとします。
  # モジュールの最上位の形を`options`に依存させると評価が循環するので、`config`の中で分岐します。
  config = lib.optionalAttrs (options ? custom.tailscale-exit-node.enable) {
    custom.tailscale-exit-node.enable = lib.mkForce false;
  };
}
