{ lib, config, ... }:
let
  dns01Cert = {
    dnsProvider = "cloudflare";
    environmentFile = config.sops.templates."cloudflare-dns-env".path;
    group = "caddy";
  };
in
{
  security.acme = {
    acceptTerms = true;
    defaults.email = "ncaq@ncaq.net";
    # ホスト上のCaddy(`caddy.nix`)が、
    # コンテナやmicroVMやホスト自身からCloudflare Tunnelを通らずに繋ぐ入口で使う証明書。
    # Cloudflare Tunnelからの接続はCaddyを通らないので、これは使わない。
    certs = {
      "garage.ncaq.net" = dns01Cert;
    }
    // lib.mapAttrs' (
      name: _: lib.nameValuePair "${name}.ncaq.net" dns01Cert
    ) config.local.niks3.instances;
  };

  sops = {
    # DNS-01チャレンジ用の環境変数ファイル。
    # lego(ACMEクライアント)がCloudflare DNS APIでTXTレコードを操作する。
    templates."cloudflare-dns-env".content = ''
      CF_DNS_API_TOKEN=${config.sops.placeholder."cloudflare-dns-api-token"}
    '';
    secrets."cloudflare-dns-api-token" = {
      sopsFile = ../../../secrets/cloudflare.yaml;
      key = "dns_api_token";
    };
  };
}
