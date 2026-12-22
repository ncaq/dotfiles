# NixOSでない環境でも、tailnet経由のniks3-privateをキャッシュサーバとして使えるようにします。
#
# NixOSでは`nixos/core/niks3.nix`がシステムの設定として入れているので、
# ここではNixOSの外だけを扱います。
# NixOSの下でもユーザの`netrc-file`を書くと、
# システムのnetrcを置き換えてしまうためです。
#
# niks3-privateは読み取りにも認証が要るので、
# APIトークンを復号できる環境でだけ有効にします。
# この条件は、tailnetに参加しているかの代わりに使っているわけではなく、
# 認証できるかという使うための前提そのものです。
# 鍵を持っていてもtailnetに届かない環境では問い合わせが失敗しますが、
# `home/core/nix-daemon.nix`の`fallback`により、
# 失敗したキャッシュサーバはしばらく問い合わせ先から外れます。
{
  config,
  lib,
  localLib,
  osConfig ? null,
  ...
}:
let
  inherit (localLib) tailnet;
in
lib.mkIf (osConfig == null && config.local.keyHolder.capabilities.encrypt) {
  nix.settings = {
    extra-substituters = map (cache: cache.url) localLib.nixCaches.private;
    extra-trusted-public-keys = map (cache: cache.key) localLib.nixCaches.private;
    # NixはHTTPの転送のたびにnetrcを読み直すので、
    # 復号したファイルが後から置かれても、置き換わっても、そのまま使われます。
    netrc-file = config.sops.templates."nix-netrc".path;
  };

  sops = {
    # 書き込みと同じAPIトークンをBasic認証のパスワードとして送ります。
    # niks3はユーザ名を無視します。
    # 理由は`nixos/core/niks3.nix`に書いています。
    secrets."niks3-private-client-api-token" = {
      sopsFile = ../../secrets/niks3-private.yaml;
      key = "api_token";
      mode = "0400";
    };
    # `netrc-file`はユーザの`nix.conf`に1つだけなので、
    # 他のサイトの認証情報が要る時はこのテンプレートに行を足します。
    # 上の`extra-substituters`は`localLib.nixCaches.private`の全てを足しますが、
    # 認証情報はキャッシュごとに違うので、netrcの行はここに個別に書きます。
    # `private`にキャッシュを足した時は、ここにも行を足します。
    templates."nix-netrc" = {
      content = ''
        machine ${
          localLib.niks3TailscaleHost {
            name = "niks3-private";
            inherit tailnet;
          }
        } login nix password ${config.sops.placeholder."niks3-private-client-api-token"}
      '';
      mode = "0400";
    };
  };
}
