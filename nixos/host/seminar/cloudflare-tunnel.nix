{
  lib,
  config,
  hardening,
  ...
}:
let
  forgejoAddr = config.machineAddresses.forgejo.guest6;
  mcpNixosAddr = config.machineAddresses.mcp-nixos.guest6;
  garageAddr = config.machineAddresses.garage.guest6;
  stalwartMcpAddr = config.machineAddresses.stalwart-mcp.guest6;
  hassAddr = config.machineAddresses.hass.guest6;
  inherit (config.local) homeAssistant;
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
      # nixpkgsの既定の`"4"`ではエッジとIPv4でしか繋がらないので、
      # IPv6を先にしてIPv4を予備にするために`"auto"`にします。
      # `"auto"`はエッジの名前解決で先頭に来たアドレスファミリを主に使います。
      # OSのアドレス選択はIPv6の経路があればIPv6を先頭にするので、
      # 普段はIPv6で繋がり、
      # IPv6で繋がらない時はしばらくIPv4へ切り替わります。
      # `"6"`にしないのは、
      # IPv6の経路が切れた時にトンネルごと止まらないようにするためです。
      edgeIPVersion = "auto";
      ingress = {
        "forgejo.ncaq.net" = "http://[${forgejoAddr}]:8080";
        "mcp-nixos.ncaq.net" = "http://[${mcpNixosAddr}]:8080";
        "garage.ncaq.net" = "http://[${garageAddr}]:3900";
        "stalwart-mcp.ncaq.net" = "http://[${stalwartMcpAddr}]:3000";
        ${homeAssistant.hostName} = "http://[${hassAddr}]:${toString homeAssistant.port}";
      }
      // lib.mapAttrs' (
        name: endpoint: lib.nameValuePair "${name}.ncaq.net" "http://${endpoint}"
      ) config.local.niks3.endpoints;
    };
  };
  # インターネットからの入口なので、
  # 設定の適用の間ずっと止めておかずに、適用の後に再起動させます。
  systemd.services.cloudflared-tunnel-seminar = {
    stopIfChanged = false;
    # 止まる時は、先にエッジへの登録を消して新しいリクエストを受けなくなってから、
    # 処理中のリクエストが終わるのを待ちます。
    # 1つでも残っていると猶予の時間まで待ち、その間は公開しているサービスが全て止まります。
    # 構成の切り替えでは転送先のコンテナも再起動するので、
    # 繋がらない転送先を待つリクエストが残りやすく、既定の30秒では20秒以上止まることがあります。
    # 猶予を過ぎたリクエストは切られますが、
    # Home AssistantのWebSocketのように終わらない接続は、長く待ってもどのみち切れます。
    environment.TUNNEL_GRACE_PERIOD = "5s";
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
      };
      "cloudflare-tunnel-credentials" = {
        sopsFile = ../../../secrets/cloudflare.yaml;
        key = "tunnel_credentials";
      };
    };
  };
  # `cloudflared tunnel info`など
  environment.systemPackages = [ config.services.cloudflared.package ];
}
