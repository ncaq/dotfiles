/**
  コンテナの中のネットワークの設定。

  vethのアドレスと経路は、nspawnが渡した値でnixpkgsの起動スクリプトが設定するので、
  ここにはアドレスを書かない。
  割り当ては`nixos/host/seminar/machine-mapping.nix`にある。

  名前解決はコンテナの中のsystemd-resolvedに任せる。
  seminarの`resolv.conf`が指すのはseminarのloopbackのスタブで、
  自分のネットワークを持つコンテナからは届かない。
  コンテナはDNSサーバを教わらないので、フォールバックの一覧がそのまま使われる。
  他のコンテナ(`nixos/container/dns.nix`)と同じく、IPv6のサーバを先に並べる。
  IPv4も持っているので、IPv4のサーバも予備として並べる。

  tailnetの名前は、tailscaledがsystemd-resolvedへ登録するMagicDNSで引ける。
*/
{ publicDns, ... }:
{
  networking = {
    # アドレスは起動スクリプトが設定済みなので、DHCPで取りに行かせない。
    useDHCP = false;
    useHostResolvConf = false;
  };

  services.resolved = {
    enable = true;
    settings.Resolve.FallbackDNS = publicDns.toResolved (publicDns.ipv6 ++ publicDns.ipv4);
  };
}
