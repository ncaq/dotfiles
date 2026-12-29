/**
  nftablesのテーブルの中身を、ルールの1行ごとに単語の並びとして読む関数の組。
  構成を評価するだけで、組み立て終わったルールセットに許可があるかを確かめるのに使う。

  文字列のまま部分一致で比べると、
  `fdf2::70`が`fdf2::700`に、`@private-networks`が`@private-networks6`に一致する。
  単語に分けておけば、そのような別のものには一致しない。

  # 返り値

  - `parse`: `networking.nftables.tables.<name>.content`を、行ごとの単語のリストのリストにする。
    引用符と、集合の波括弧とカンマは区切りとして扱うので、
    `iifname "eth0"`と`iifname eth0`も、`{ 22, 80 }`と`22`も同じように引ける。
    範囲(`60000-61000`)は1つの単語のままにする
  - `matches`: ルールが、渡した単語を全て含むか。
    単語の順序は見ない
*/
{ lib }:
let
  parse =
    content:
    map (
      line:
      lib.filter (word: word != "") (
        lib.splitString " " (lib.replaceStrings [ "," "\"" "{" "}" ] [ " " " " " " " " ] line)
      )
    ) (lib.splitString "\n" content);
  matches = words: rule: lib.subtractLists rule words == [ ];

  # 以下は末尾の`assert`のための入力。
  parsed = parse ''
    iifname "eth0" ip6 daddr { fd00::1, fd00::2 } tcp dport 443 accept
      iifname eth1 udp dport 60000-61000 accept
  '';
  matching = words: lib.count (matches words) parsed;
in
assert lib.assertMsg (
  matching [
    "eth0"
    "fd00::2"
    "443"
  ] == 1
) "引用符と集合を含むルールが引けません: ${builtins.toJSON parsed}";
assert lib.assertMsg (
  matching [
    "eth1"
    "60000-61000"
  ] == 1
) "字下げしたルールか範囲が引けません: ${builtins.toJSON parsed}";
assert lib.assertMsg (matching [ "fd00::" ] == 0) "単語の一部だけでも一致しています";
assert lib.assertMsg (
  matching [
    "eth1"
    "443"
  ] == 0
) "別のルールの単語を混ぜても一致しています";
{
  inherit parse matches;
}
