/**
  名前解決に使う公開DNSサーバの一覧を、アドレスファミリごとに分けたものを、
  `publicDns`として他のモジュールへ渡す。

  型: { ipv6 :: [Server]; ipv4 :: [Server]; toResolved :: [Server] -> [String]; }
  ただし`Server`は`{ address :: String; name :: String; }`。

  以下が同じ一覧を使う。

  - 実機のホストのsystemd-resolved(`nixos/hardware/networking.nix`)
  - コンテナのsystemd-resolvedのフォールバック(`nixos/container/dns.nix`)
  - Home Assistantのコンテナが自宅LANのルータから使うIPv4のサーバ(`nixos/host/seminar/home-assistant/lan-ipv4.nix`)
  - microVMのsystemd-networkd(`nixos/microvm/tap.nix`)
  - NixOS Containerのゲストとして動くホストのsystemd-resolvedのフォールバック(`nixos/host/ynspise/network.nix`)

  それぞれに書くと、
  サーバを入れ替えた時や並び順を変えた時に片方だけが古いまま残る。

  使う側は`ipv6`を先に、`ipv4`を後ろに並べる。
  systemd-resolvedは先頭のサーバを使い、応答しなくなった時に次へ移るので、
  並び順がそのまま優先順位になる。
  IPv4のサーバはIPv6で届かない時の予備にする。
  IPv4でインターネットへ出られないマシンには`ipv4`を渡さない。
  アドレスファミリごとにフィールドを分けているのは、
  使う側がアドレスの文字列からアドレスファミリを推測せずに済むようにするため。

  tailnetの端末が使うDNSサーバは、
  infra.ncaq.netの`tailscale/dns.tf`に同じ方針で別に書いている。
*/
{
  _module.args.publicDns = {
    # CloudflareのDNSリゾルバが稀に不調になることがあるためGoogleでも解決できるように、
    # 両者を混在させる。
    # `name`はDNS over TLSでサーバの証明書を確かめる名前。
    ipv6 = [
      # Cloudflare
      {
        address = "2606:4700:4700::1111";
        name = "one.one.one.one";
      }
      {
        address = "2606:4700:4700::1001";
        name = "one.one.one.one";
      }
      # Google
      {
        address = "2001:4860:4860::8888";
        name = "dns.google";
      }
      {
        address = "2001:4860:4860::8844";
        name = "dns.google";
      }
    ];
    ipv4 = [
      # Cloudflare
      {
        address = "1.1.1.1";
        name = "one.one.one.one";
      }
      {
        address = "1.0.0.1";
        name = "one.one.one.one";
      }
      # Google
      {
        address = "8.8.8.8";
        name = "dns.google";
      }
      {
        address = "8.8.4.4";
        name = "dns.google";
      }
    ];

    # systemd-resolvedへ渡す、DNS over TLSで確かめる名前付きの`"<address>#<name>"`の形にする。
    # ここに置いて、ホストとコンテナで組み立て方が食い違わないようにする。
    toResolved = map (server: "${server.address}#${server.name}");
  };
}
