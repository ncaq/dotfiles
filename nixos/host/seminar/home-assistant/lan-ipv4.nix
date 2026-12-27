/**
  Home Assistantを、自宅LANのIPv4の機器と直に話せるようにする。

  Home Assistantの統合には、IPv6でも届く機器にIPv4で繋ぐものが多い。
  さらに、DLNAやUPnPの機器を見付けるSSDPのマルチキャストと、
  Wake-on-LANのブロードキャストは、ホストを経由する転送では届かない。
  `matter.nix`のmacvlanに、IPv4のアドレスも持たせる。
  SSDPで機器を見付けるには、`matter.nix`に書いた画面でのインタフェースの選択も要る。

  Wake-on-LANの統合を画面から追加する時は、
  ブロードキャストアドレスに自宅LANのもの(`192.168.10.255`)を入力する。
  既定の`255.255.255.255`は、デフォルト経路のあるホストとのvethへ出てしまう。
*/
{
  lib,
  config,
  localLib,
  ...
}:
let
  inherit (config.local.homeAssistant) lanInterface lanAddress4;
  inherit (config.local.lan) ipv4Subnet;
  guestLanInterface = localLib.nspawnIfname "mv-${lanInterface}";
  prefixLength = lib.last (lib.splitString "/" ipv4Subnet);
  ssdpAddress = "239.255.255.250";
in
{
  containers.hass.config = {
    systemd.network.networks."20-lan".address = [ "${lanAddress4}/${prefixLength}" ];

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
