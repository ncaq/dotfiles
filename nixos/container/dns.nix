{ lib, localLib, ... }:
let
  inherit (localLib) publicDns;
  # systemd-resolvedへ渡す、DNS over TLSで確かめる名前付きの形。
  # ホストの設定(`nixos/native-linux/networking.nix`)と同じ形にする。
  withName = map (server: "${server.address}#${server.name}");
in
{
  # コンテナのsystemd-resolvedもホストと同じ公開DNSを使う。
  # コンテナはDNSサーバを教わらないので、フォールバックの一覧がそのまま使われる。
  # 何も書かないとsystemdに組み込まれた一覧になり、IPv4のサーバが先に並ぶ。
  # IPv6のサーバを先に並べ、IPv4を持たないコンテナからはIPv4のサーバに届かないので外す。
  options.containers = lib.mkOption {
    type = lib.types.attrsOf (
      lib.types.submodule (
        { config, ... }:
        let
          # 自分のネットワークを持たないコンテナはホストのIPv4をそのまま使える。
          hasIpv4 = !config.privateNetwork || config.localAddress != null;
        in
        {
          config.config.services.resolved.settings.Resolve.FallbackDNS = withName (
            publicDns.ipv6 ++ lib.optionals hasIpv4 publicDns.ipv4
          );
        }
      )
    );
  };
}
