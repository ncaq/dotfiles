/**
  モジュールの隣に置いたテストを、ファイルごとに`checks`のderivationにする。
  評価時にしか走らない純粋なNixのテストと、
  モジュールだけを読み込んだマシンで実際に動かすNixOS Testの2種類がある。

  型: { lib, localLib, runCommand, testers } -> AttrSet Derivation

  何を集めるか:
    リポジトリの中の、名前が`.test.nix`で終わるファイルを再帰的に集めて、1ファイルを1つのテストにする。
    評価のテストは`{ lib }`を受け取り、全ての表明を通ると`true`を返す。
    NixOS Testは`{ testers }`か`{ lib, testers }`を受け取り、`testers.runNixOSTest`のderivationを返す。
    どちらも`lib/`の定義を使うテストは`localLib`も受け取れる。
    置き場所と名前の付け方は`test/README.md`に書いている。

  属性名:
    `nix-test-`に、リポジトリのルートからの相対パスの`.test.nix`を除いて、
    `/`と`.`を`-`へ置き換えたものを付ける。
    例えば`nixos/container/socket-activation.exec-start.test.nix`は、
    `nix-test-nixos-container-socket-activation-exec-start`になる。

  なぜ`checks`へ載せるか:
    実装のファイルから読み込まれないテストは、
    どこかから評価しない限り走らない。
    CIで必ず走らせたい。

  なぜファイルごとにderivationを分けるか:
    `nix-fast-build`は`checks`の属性ごとに評価のワーカへ割り振るので、
    分けておくと評価が並列に進む。
    落ちた時にどのトピックのテストかが属性名で分かる。
*/
{
  lib,
  localLib,
  runCommand,
  testers,
}:
let
  root = ../.;

  suffix = ".test.nix";

  isTest = path: lib.hasSuffix suffix (toString path);

  nameOf =
    path:
    "nix-test-"
    + lib.replaceStrings [ "/" "." ] [ "-" "-" ] (
      lib.removeSuffix suffix (lib.removePrefix "./" (lib.path.removePrefix root path))
    );

  # `builtins.seq`でテストの値を強制してからビルドを成功させる。
  # 強制はderivationのinstantiation時にだけ起きるので、
  # `nix flake show`のように属性へ触れるだけのコマンドではテストは走らない。
  #
  # `testers`を受け取るテストは、モジュールを実際に動かすNixOS Testで、
  # 返したderivationをそのまま載せる。
  # どちらの形かは関数の引数で見分けるので、見分けるためにテストの値を強制することはない。
  mkNixTest =
    path:
    let
      name = nameOf path;
      test = import path;
    in
    lib.nameValuePair name (
      if lib.functionArgs test ? testers then
        # `lib`を使わないテストが受け取らずに済むように、求められた引数だけを渡す。
        test (builtins.intersectAttrs (lib.functionArgs test) { inherit lib localLib testers; })
      else
        let
          result = test (builtins.intersectAttrs (lib.functionArgs test) { inherit lib localLib; });
        in
        runCommand name {
          passed = builtins.seq (
            assert result;
            result
          ) name;
        } ''echo "$passed" > "$out"''
    );

  tests = map mkNixTest (lib.filter isTest (lib.filesystem.listFilesRecursive root));

  # `/`と`.`を`-`へ置き換えるので、`a/b-c.test.nix`と`a-b/c.test.nix`のような別のファイルが同じ名前になり得る。
  # `lib.listToAttrs`は重複した名前の片方を黙って捨てるので、
  # テストが`checks`から消えたことに気付けるように評価を止める。
  names = map (test: test.name) tests;
  duplicateNames = lib.unique (lib.filter (name: lib.count (other: other == name) names > 1) names);
in
assert lib.assertMsg (
  duplicateNames == [ ]
) "テストの属性名が衝突しています: ${lib.concatStringsSep ", " duplicateNames}";
lib.listToAttrs tests
