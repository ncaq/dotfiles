/**
  systemd-nspawnがホスト側のインタフェースに実際に付ける名前を返す。

  型: String -> String

  Linuxのインタフェース名は15文字までしか持てない(IFNAMSIZは終端のNULを含めて16)。
  systemdは収まらない名前を、先頭11文字に、
  元の名前のSipHash-2-4の下位24ビットをURL安全なbase64にした4文字を足した名前に縮める。
  `ve-niks3-private`は`ve-niks3-preMOW`になる。
  元の名前はaltnameとして残るが、nftablesの`iifname`は主名しか見ないので、
  firewallのルールには縮めた後の名前が要る。

  systemdの`src/shared/netif-util.c`の`net_shorten_ifname`と同じ計算で、鍵もそこから写している。
  systemdが方式を変えると、ここの結果は実機と合わなくなる。
  その時はこの名前で書いたルールが何にも一致しなくなるので、通信は閉じる側に倒れる。

  振る舞いを末尾の`assert`で固定している。期待する値はseminarの実機で付いた名前。
*/
{ lib }:
let
  siphash24 = import ./siphash24.nix { inherit lib; };
  # systemdの`SHORTEN_IFNAME_HASH_KEY`。
  key = map lib.fromHexString [
    "e1"
    "90"
    "a4"
    "04"
    "a8"
    "ef"
    "4b"
    "51"
    "8c"
    "cc"
    "c3"
    "3a"
    "9f"
    "11"
    "fc"
    "a2"
  ];
  # 名前として使える長さ。
  maxLength = 15;
  # 縮める時に残る先頭の長さ。15文字からハッシュの4文字を引いた11。
  keptLength = maxLength - 4;
  base64Url = lib.stringToCharacters "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_";
  # 2の冪。Nixにはビットシフトが無いので除算で右へずらす。
  pow2 = n: builtins.foldl' (acc: _: acc * 2) 1 (builtins.genList lib.id n);
  # ハッシュ値を`shift`ビット右へずらした下位6ビットの文字。
  # 使うのは下位24ビットまでなので、下位32ビットだけを見れば足りる。
  sextetAt = hash: shift: builtins.elemAt base64Url (builtins.bitAnd (hash.lo / pow2 shift) 63);
  nspawnIfname =
    name:
    if lib.stringLength name <= maxLength then
      name
    else
      let
        hash = siphash24 {
          inherit key;
          message = map lib.strings.charToInt (lib.stringToCharacters name);
        };
      in
      lib.substring 0 keptLength name
      + lib.concatMapStrings (sextetAt hash) [
        18
        12
        6
        0
      ];
in
assert lib.assertMsg (nspawnIfname "ve-open-webui" == "ve-open-webui") "収まる名前を変えました";
assert lib.assertMsg (nspawnIfname "ve-niks3-public" == "ve-niks3-public") "ちょうど15文字の名前を縮めました";
assert lib.assertMsg (nspawnIfname "ve-niks3-private" == "ve-niks3-preMOW") "16文字の名前が実機と違います";
assert lib.assertMsg (
  nspawnIfname "ve-github-runner-dotfiles-x64" == "ve-github-retAS"
) "dotfilesのランナの名前が実機と違います";
assert lib.assertMsg (
  nspawnIfname "ve-github-runner-cdn-ncaq-net-x64" == "ve-github-rmifz"
) "cdn.ncaq.netのランナの名前が実機と違います";
nspawnIfname
