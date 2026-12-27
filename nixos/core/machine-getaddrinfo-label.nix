/**
  コンテナとmicroVMの中のglibcに、IPv6の宛先を先に並べさせるラベルの表を、
  `machineGetaddrinfoLabel`として他のモジュールへ渡す。

  型: AttrSet

  `networking.getaddrinfo.label`へそのまま渡す。
  以下が同じ表を使う。

  - コンテナ(`nixos/container/template.nix`)
  - microVM(`nixos/microvm/getaddrinfo.nix`)
  - NixOS Containerのゲストとして動くホスト(`nixos/host/ynspise/network.nix`)

  コンテナとmicroVMはULAとプライベートなIPv4しか持たない。
  glibcの既定の表ではULA(`fc00::/7`)のラベルがグローバルなIPv6(`::/0`)と違うので、
  インターネットの宛先を並べる時に、
  送信元と宛先のラベルが揃うIPv4の方が先になる(RFC 6724の規則5)。
  ULAから出るパケットはホストがmasqueradeするので、
  グローバルなIPv6の宛先にも届く。
  マシンに配るプレフィックスのラベルを`::/0`と同じにして、
  優先度の高いIPv6が先に並ぶようにする。

  ラベルを1つでも書くとglibcの既定の表は使われなくなるので、
  既定の表を全て書き写した上で1行を足している。

  効くのは`getaddrinfo`の並び順に従うプログラムだけ。
  Goのnetは自分の表で並べるので、IPv4が先のままになる。
*/
{
  _module.args.machineGetaddrinfoLabel = {
    # ここから8行がglibcの既定の表。
    "::1/128" = 0;
    "::/0" = 1;
    "2002::/16" = 2;
    "::/96" = 3;
    "::ffff:0:0/96" = 4;
    "fec0::/10" = 5;
    "fc00::/7" = 6;
    "2001:0::/32" = 7;
    # コンテナとmicroVMに配るULAのプレフィックス。
    # 値の由来は`nixos/isolate/machine-address4.nix`に書いてある。
    "fdf2:a855:5a3f::/48" = 1;
  };
}
