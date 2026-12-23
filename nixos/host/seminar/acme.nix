{ lib, config, ... }:
let
  dns01Cert = {
    dnsProvider = "cloudflare";
    environmentFile = config.sops.templates."cloudflare-dns-env".path;
    group = "caddy";
  };
in
{
  # ホスト上のCaddy(`caddy.nix`)が、
  # コンテナやmicroVMやホスト自身からCloudflare Tunnelを通らずに繋ぐ入口で使う証明書。
  # Cloudflare Tunnelからの接続はCaddyを通らないので、これは使わない。
  security.acme.certs = {
    "garage.ncaq.net" = dns01Cert;
  }
  // lib.mapAttrs' (
    name: _: lib.nameValuePair "${name}.ncaq.net" dns01Cert
  ) config.local.niks3.instances;
}
