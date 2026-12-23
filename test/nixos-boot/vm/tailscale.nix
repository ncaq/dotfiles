# Tailscaleを前提にするもののうち、
# ユニットではないので`../tailscale-dependents.nix`が集められないものを止めます。
{ lib, options, ... }:
{
  # NetworkManagerのdispatcherのスクリプトで、
  # ネットワークが変わるたびに`tailscale`コマンドでexit nodeを切り替えようとします。
  # オプションはラップトップの層にしか無いので、あるかどうかで分岐します。
  # モジュールの最上位の形を`options`に依存させると評価が循環するので、`config`の中で分岐します。
  config = lib.optionalAttrs (options ? custom.tailscale-exit-node.enable) {
    custom.tailscale-exit-node.enable = lib.mkForce false;
  };
}
