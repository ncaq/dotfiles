/**
  プレフィックス長の無いIPv6アドレスを1つ受け付けるオプションの型。

  型: OptionType

  判定は`parse-ipv6.nix`に任せる。
  正規表現で見ると`fdf2::1::2`のような読めない入力を通して、
  nftablesのルールセットの検査や`tailscale serve`の実行で初めて失敗する。
  プレフィックス長付きは範囲を渡せてしまうので受け付けない。

  値は書いたままの形で残し、揃えた形には変えない。
  揃えた形が要る検査は、使う側が`parseIpv6`を呼ぶ。

  # 引数

  - `lib`: 型の組み立てに使う
*/
{ lib }:
let
  parseIpv6 = import ./parse-ipv6.nix { inherit lib; };
  ipv6AddressType = lib.types.addCheck lib.types.str (address: parseIpv6 address != null) // {
    description = "IPv6 address without prefix length";
  };
in
# loopbackとコンテナのアドレスは通す。
assert lib.assertMsg (ipv6AddressType.check "::1") "loopbackを弾きました";
assert lib.assertMsg (ipv6AddressType.check "fdf2:a855:5a3f:100::121") "ULAを弾きました";
# 読めないアドレスやアドレス1つでないものは弾く。
assert lib.assertMsg (!ipv6AddressType.check "::1/128") "プレフィックス長付きの入力を通しました";
assert lib.assertMsg (!ipv6AddressType.check "fdf2::1::2") "`::`が2つある入力を通しました";
assert lib.assertMsg (!ipv6AddressType.check "192.168.100.121") "IPv4アドレスを通しました";
ipv6AddressType
