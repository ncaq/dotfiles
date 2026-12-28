/**
  Home Assistantを、自宅LANのIPv4の機器と直に話せるようにする。

  Home Assistantの統合には、IPv6でも届く機器にIPv4で繋ぐものが多い。
  さらに、DLNAやUPnPの機器を見付けるSSDPのマルチキャストと、
  Wake-on-LANのブロードキャストは、ホストを経由する転送では届かない。
  `matter.nix`のmacvlanに、IPv4のアドレスも持たせる。
*/
{
  lib,
  config,
  localLib,
  publicDns,
  ...
}:
let
  inherit (config.local.homeAssistant) lanInterface lanAddress4;
  inherit (config.local.lan) ipv4Subnet gateway4;
  guestLanInterface = localLib.nspawnIfname "mv-${lanInterface}";
  prefixLength = lib.last (lib.splitString "/" ipv4Subnet);
  ssdpAddress = "239.255.255.250";
in
{
  # ホストとのvethにはIPv4を持たせず、IPv4ではインターネットへも自宅LANのルータから直に出る。
  #
  # `dhcp`の統合は、範囲の全てのアドレスの名前をルータにPTRで問い合わせて探しもする。
  # 名前の返ったものだけを、ARPで得たMACアドレスと組にする。
  # 探す範囲と問い合わせる先はIPv4のデフォルト経路から決まり、Home Assistantの設定では選べない。
  # デフォルト経路がホストとのvethにあると、自分しか居ない/32だけを探して終わる。
  # 今のルータはLANの機器のPTRに答えないので、答えるDNSサーバを置くまでは何も見付からない。
  #
  # IPv4の宛先は`local.machineEgress`で絞られなくなるが、届く範囲は広がらない。
  # 自宅LANへは元からmacvlanで届き、tailnetと他のコンテナへの経路はルータに無い。
  machineAddresses.hass.ipv4 = false;

  containers.hass.config = {
    systemd.network.networks."20-lan" = {
      address = [ "${lanAddress4}/${prefixLength}" ];
      gateway = [ gateway4 ];
    };

    # `nixos/container/dns.nix`は、vethにIPv4の無いコンテナにはIPv6のサーバだけを渡す。
    # ここではルータからIPv4のサーバにも届くので、予備として後ろに足す。
    services.resolved.settings.Resolve.FallbackDNS = lib.mkAfter (publicDns.toResolved publicDns.ipv4);

    networking = {
      # SSDPの探索はマルチキャストで送るので、機器から直に返る応答はconntrackに載らない。
      # 応答の送信元のポートも決まっていない。
      # 探索を送ったポートだけを、応答を待つ短い間だけ開ける。
      nftables.tables.nixos-fw.content = ''
        set ssdp-search-ports {
          comment "Source ports of recent SSDP searches"
          type inet_service
          flags dynamic, timeout
          timeout 10s
          size 1024
        }

        chain ssdp-search {
          type filter hook output priority filter; policy accept;
          oifname "${guestLanInterface}" ip daddr ${ssdpAddress} udp dport 1900 update @ssdp-search-ports { udp sport }
        }
      '';
      # 機器を見付けるmDNSとSSDPだけを受ける。
      #
      # DLNAの再生機器が状態の変化を知らせるHTTPの通知は、受けずに落とす。
      # Home Assistantは通知の購読に成功すると音量などを取りに行かなくなるので、
      # 機器の側で変えた音量などは画面に反映されない。
      # 反映させたくなったら、`dlna_dmr`の統合の設定で待ち受けるポートを固定して、
      # そのTCPのポートをここで許可する。
      firewall.extraInputRules = ''
        iifname "${guestLanInterface}" ip saddr ${ipv4Subnet} udp dport 5353 accept comment "mDNS from LAN (IPv4)"
        iifname "${guestLanInterface}" ip saddr ${ipv4Subnet} ip daddr ${ssdpAddress} udp dport 1900 accept comment "SSDP advertisements from LAN"
        iifname "${guestLanInterface}" ip saddr ${ipv4Subnet} udp dport @ssdp-search-ports accept comment "SSDP search responses from LAN"
      '';
    };
  };
}
