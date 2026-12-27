/**
  コンテナの中のネットワークの設定。

  vethのアドレスと経路は、nspawnが渡した値でnixpkgsの起動スクリプトが設定するので、
  ここにはアドレスを書かない。
  割り当ては`nixos/host/seminar/machine-mapping.nix`にある。

  名前解決とフォールバックのDNSサーバは、
  他のコンテナへ`nixos/container/template.nix`と`nixos/container/dns.nix`が入れている設定と揃える。
  IPv4も持っているので、IPv4のサーバも予備として並べる。

  tailnetの名前は、tailscaledがsystemd-resolvedへ登録するMagicDNSで引ける。
*/
{ publicDns, machineGetaddrinfoLabel, ... }:
{
  networking = {
    # 他のコンテナへ`nixos/container/template.nix`が入れている設定と揃える。
    getaddrinfo.label = machineGetaddrinfoLabel;

    # アドレスは起動スクリプトが設定済みなので、DHCPで取りに行かせない。
    useDHCP = false;
    useHostResolvConf = false;

    # garageとniks3の名前を、vethのseminar側のアドレスで待ち受けるseminarのCaddyへ向ける。
    # 向ける名前とアドレスは`nixos/host/seminar/caddy.nix`の`local.caddyMachineHosts`が決めていて、
    # このホストはseminarの構成を読めないので、同じ値をここにも書く。
    hosts."fdf2:a855:5a3f:100::130" = [
      "garage.ncaq.net"
      "niks3-private.ncaq.net"
      "niks3-public.ncaq.net"
    ];
  };

  services.resolved = {
    enable = true;
    settings.Resolve.FallbackDNS = publicDns.toResolved (publicDns.ipv6 ++ publicDns.ipv4);
  };
}
