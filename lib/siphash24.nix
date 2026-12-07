/**
  SipHash-2-4。

  型: { key :: [Int], message :: [Int] } -> { hi :: Int, lo :: Int }

  `key`は16バイト、`message`は任意の長さのバイトの列で、どちらも0から255の整数のリスト。
  結果は64ビットのハッシュ値を、上位32ビットの`hi`と下位32ビットの`lo`に分けたもの。

  systemdがインタフェース名を縮める時に使うハッシュを、Nixの評価の中で再現するために置いている。
  使っているのは`nspawn-ifname.nix`。

  Nixの整数は64ビットの符号付きで、溢れると評価エラーになる。
  符号無し64ビットの加算と回転をそのまま書けないので、
  64ビットの値を32ビットずつの2つの整数で持って、桁上がりを手で運ぶ。
  ビットシフトの組み込み関数も無いので、2の冪の乗算と除算で代える。

  振る舞いを末尾の`assert`で固定している。
*/
{ lib }:
let
  inherit (builtins)
    bitAnd
    bitOr
    bitXor
    foldl'
    genList
    length
    ;
  mask32 = 4294967295;
  pow2 = n: foldl' (acc: _: acc * 2) 1 (genList lib.id n);
  word = hi: lo: { inherit hi lo; };
  add =
    a: b:
    let
      lo = a.lo + b.lo;
    in
    word (bitAnd (a.hi + b.hi + lo / pow2 32) mask32) (bitAnd lo mask32);
  xor = a: b: word (bitXor a.hi b.hi) (bitXor a.lo b.lo);
  # 左へ`n`ビット回す。SipHashが回すのは32ビット以下だけ。
  rotl =
    n: a:
    if n == 32 then
      word a.lo a.hi
    else
      let
        left = pow2 n;
        right = pow2 (32 - n);
      in
      word (bitOr (bitAnd (a.hi * left) mask32) (a.lo / right)) (
        bitOr (bitAnd (a.lo * left) mask32) (a.hi / right)
      );
  # 4バイトを、先頭を最下位とするリトルエンディアンの32ビットとして読む。
  le32 = bytes: foldl' (acc: byte: acc * 256 + byte) 0 (lib.reverseList bytes);
  # 8バイトをリトルエンディアンの64ビットとして読む。
  le64 = bytes: word (le32 (lib.sublist 4 4 bytes)) (le32 (lib.sublist 0 4 bytes));
  # 初期値に混ぜる定数。
  # 仕様は`somepseudorandomlygeneratedbytes`という文字列を8文字ずつビッグエンディアンで読んだ値にしている。
  constant = text: le64 (lib.reverseList (map lib.strings.charToInt (lib.stringToCharacters text)));
  round =
    {
      v0,
      v1,
      v2,
      v3,
    }:
    let
      a0 = add v0 v1;
      a1 = xor (rotl 13 v1) a0;
      b0 = rotl 32 a0;
      a2 = add v2 v3;
      a3 = xor (rotl 16 v3) a2;
      c0 = add b0 a3;
      b3 = xor (rotl 21 a3) c0;
      b2 = add a2 a1;
      b1 = xor (rotl 17 a1) b2;
      c2 = rotl 32 b2;
    in
    {
      v0 = c0;
      v1 = b1;
      v2 = c2;
      v3 = b3;
    };
  rounds = count: state: foldl' (current: _: round current) state (genList lib.id count);
  # 8バイトのブロック1つを状態へ混ぜる。
  compress =
    state: block:
    let
      mixed = rounds 2 (state // { v3 = xor state.v3 block; });
    in
    mixed // { v0 = xor mixed.v0 block; };
  siphash24 =
    { key, message }:
    let
      k0 = le64 (lib.sublist 0 8 key);
      k1 = le64 (lib.sublist 8 8 key);
      initial = {
        v0 = xor k0 (constant "somepseu");
        v1 = xor k1 (constant "dorandom");
        v2 = xor k0 (constant "lygenera");
        v3 = xor k1 (constant "tedbytes");
      };
      size = length message;
      blockCount = size / 8;
      blocks = genList (index: le64 (lib.sublist (index * 8) 8 message)) blockCount;
      # 最後のブロックは、余りのバイトを下位から詰めて、最上位のバイトに全体の長さを置く。
      rest = lib.sublist (blockCount * 8) 7 message;
      last = le64 (rest ++ genList (_: 0) (7 - length rest) ++ [ (bitAnd size 255) ]);
      compressed = foldl' compress initial (blocks ++ [ last ]);
      final = rounds 4 (compressed // { v2 = xor compressed.v2 (word 0 255); });
    in
    xor (xor final.v0 final.v1) (xor final.v2 final.v3);

  # SipHashの仕様と参照実装が載せているテストベクタ。鍵は00から0fの16バイト。
  referenceKey = genList lib.id 16;
  hex = lib.fromHexString;
in
assert lib.assertMsg (
  siphash24 {
    key = referenceKey;
    message = genList lib.id 15;
  } == word (hex "a129ca61") (hex "49be45e5")
) "00から0eの15バイトのハッシュ値が仕様の例と違います";
assert lib.assertMsg (
  siphash24 {
    key = referenceKey;
    message = [ ];
  } == word (hex "726fdb47") (hex "dd0e0e31")
) "空の入力のハッシュ値が参照実装のテストベクタと違います";
siphash24
