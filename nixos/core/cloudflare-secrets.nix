{ lib, config, ... }:
# 暗号鍵が無いホストでシークレットを宣言すると、復号に失敗するため(`nixos/core/sops.nix`)。
lib.mkIf config.local.keyHolder.capabilities.encrypt {
  sops = {
    # security.acmeのDNS-01チャレンジ用環境変数ファイル。
    # lego(ACMEクライアント)がCloudflare DNS APIでTXTレコードを操作する。
    templates."cloudflare-dns-env" = {
      content = ''
        CF_DNS_API_TOKEN=${config.sops.placeholder."cloudflare-dns-api-token"}
      '';
      owner = "root";
      group = "root";
      mode = "0400";
    };
    secrets = {
      "cloudflare-dns-api-token" = {
        sopsFile = ../../secrets/cloudflare.yaml;
        key = "dns_api_token";
        owner = "root";
        group = "root";
        mode = "0400";
      };
    };
  };
}
