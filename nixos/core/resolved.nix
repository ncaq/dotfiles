# systemd-resolvedを動かすホストに共通の、名前解決の暗号化と検証の方針。
#
# どのDNSサーバへ問い合わせるかは、resolvedを有効にする側がそれぞれ決める。
# WSLではresolvedを有効にしていないので、有効な時だけ設定する。
{ lib, config, ... }:
{
  services.resolved.settings.Resolve = lib.mkIf config.services.resolved.enable {
    # tailnetはシステムのDNS設定を上書きしないようにしているので、
    # Tailscaleの内部DNSサーバに流れるのはtailnetの名前だけ。
    # それ以外の問い合わせはここの設定で解決するので、
    # DNS over TLSで暗号化して、DNSSECも手元で検証する。
    # exit nodeを使っている間だけは全ての問い合わせがTailscaleへ流れる。
    #
    # DNS over TLSで確かめるサーバの証明書の名前は、
    # 問い合わせ先に使う`nixos/core/public-dns.nix`の一覧に付いている。
    DNSSEC = "true";
    DNSOverTLS = "true";
    # LLMNRはDNSで引けなかった名前をリンクローカルにマルチキャストで問い合わせて、
    # 名乗り出た相手を認証無しに信じる仕組みなので、
    # 同じリンクにいる攻撃者が任意の名前を自分に向けられる(Responder系の攻撃)。
    # 実機のホストの探索はwsddとavahi(mDNS)で足りていて、
    # ゲストのリンクの先にはホストしか居ないので、問い合わせる側としても無効にする。
    LLMNR = "false";
  };
}
