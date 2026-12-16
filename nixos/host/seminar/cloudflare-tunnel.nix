{
  config,
  hardening,
  ...
}:
let
  forgejoAddr = config.machineAddresses.forgejo.guest6;
  mcpNixosAddr = config.machineAddresses.mcp-nixos.guest6;
  garageAddr = config.machineAddresses.garage.guest6;
  niks3PublicAddr = config.machineAddresses.niks3-public.guest6;
  niks3PrivateAddr = config.machineAddresses.niks3-private.guest6;
  stalwartMcpAddr = config.machineAddresses.stalwart-mcp.guest6;
in
{
  # To initialize (first time only):
  # ```
  # cloudflared tunnel login
  # ```
  # Then copy cert.pem content to cert_pem key and
  # tunnel credentials JSON to tunnel_credentials key in the sops file.
  services.cloudflared = {
    enable = true;
    certificateFile = config.sops.secrets."cloudflare-cert".path;
    tunnels.seminar = {
      default = "http_status:404";
      credentialsFile = config.sops.secrets."cloudflare-tunnel-credentials".path;
      ingress = {
        "forgejo.ncaq.net" = "http://[${forgejoAddr}]:8080";
        "mcp-nixos.ncaq.net" = "http://[${mcpNixosAddr}]:8080";
        "garage.ncaq.net" = "http://[${garageAddr}]:3900";
        "niks3-public.ncaq.net" = "http://[${niks3PublicAddr}]:5751";
        "niks3-private.ncaq.net" = "http://[${niks3PrivateAddr}]:5751";
        "stalwart-mcp.ncaq.net" = "http://[${stalwartMcpAddr}]:3000";
      };
    };
  };
  # インターネットからの入口なので、
  # 設定の適用の間ずっと止めておかずに、適用の後に再起動させます。
  systemd.services.cloudflared-tunnel-seminar = {
    stopIfChanged = false;
    # nixpkgsのモジュールは`DynamicUser`で動かすだけなので、ハードニングを足します。
    # Cloudflareのエッジへ繋いでコンテナとmicroVMへ中継するだけで、ファイルは書きません。
    serviceConfig = hardening.network;
  };
  # Cloudflare TunnelがQUICを使うときのライブラリである、
  # quic-goの推奨ガイドラインに従って、
  # UDPバッファサイズを増大させます。
  # [UDP Buffer Sizes](https://github.com/quic-go/quic-go/wiki/UDP-Buffer-Sizes)
  boot.kernel.sysctl = {
    "net.core.rmem_max" = 7500000;
    "net.core.wmem_max" = 7500000;
  };
  sops = {
    secrets = {
      "cloudflare-cert" = {
        sopsFile = ../../../secrets/cloudflare.yaml;
        key = "cert_pem";
        owner = "root";
        group = "root";
        mode = "0400";
      };
      "cloudflare-tunnel-credentials" = {
        sopsFile = ../../../secrets/cloudflare.yaml;
        key = "tunnel_credentials";
        owner = "root";
        group = "root";
        mode = "0400";
      };
    };
  };
  # `cloudflared tunnel info`など
  environment.systemPackages = [ config.services.cloudflared.package ];
}
