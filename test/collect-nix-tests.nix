/**
  モジュールの隣に置いたテストを、ファイルごとに`checks`のderivationにする。
  評価時にしか走らない純粋なNixのテストと、
  モジュールや実機の構成の一部を実際に動かすテストの2種類がある。

  型: { lib, localLib, hostDefs, system, runCommand, testers } -> AttrSet Derivation

  何を集めるか:
    リポジトリの中の、名前が`.test.nix`で終わるファイルを再帰的に集めて、1ファイルを1つのテストにする。
    評価のテストは、全ての表明を通ると`true`を返す。
    実際に動かすテストは`testers`か`runCommand`を受け取り、derivationを返す。
    どちらも、下の引数のうち求めたものだけを受け取る。
    置き場所と名前の付け方は`test/README.md`に書いている。

  テストが受け取れる引数:
    - `lib`と`localLib`
    - `testers`: `testers.runNixOSTest`でマシンを動かすテストが受け取る
    - `runCommand`: マシンを動かさずに、ビルドの中でプログラムを動かすテストが受け取る
    - ホストの名前(`seminar`など): そのホストの実機の構成。`lib.nixosSystem`の返り値で、
      `seminar.config`や`seminar.pkgs`を読む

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
  hostDefs,
  system,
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

  availableArgs = {
    inherit
      lib
      localLib
      runCommand
      testers
      ;
  }
  // lib.mapAttrs (_: def: def.nixosSystem) hostDefs;

  # テストの値を強制するのは、derivationのinstantiation時だけにする。
  # `nix flake show`のように属性へ触れて名前を読むだけのコマンドで、
  # テストや実機の構成を評価しないためである。
  # どちらの形のテストかも関数の引数で見分けて、見分けるために値を強制することはしない。
  mkNixTest =
    path:
    let
      name = nameOf path;
      test = import path;
      wanted = lib.functionArgs test;
      # `lib`を使わないテストが受け取らずに済むように、求められた引数だけを渡す。
      result = test (builtins.intersectAttrs wanted availableArgs);
    in
    lib.nameValuePair name (
      if wanted ? testers || wanted ? runCommand then
        # テストの最上位の`assert`は、返したderivationに触れるだけで評価されるので包む。
        lib.lazyDerivation {
          derivation = result;
          passthru = {
            inherit name;
          }
          // lib.optionalAttrs (wanted ? testers) {
            # 失敗を調べる時に、マシンを対話的に動かすためのもの。
            inherit (result) driverInteractive;
          };
        }
      else
        # `builtins.seq`でテストの値を強制してからビルドを成功させる。
        runCommand name {
          passed = builtins.seq (
            assert result;
            result
          ) name;
        } ''echo "$passed" > "$out"''
    );

  # 実機の構成を受け取るテストは、そのホストと同じ`system`でだけ動かせる。
  runsOnSystem =
    path:
    lib.all (def: def.system == system) (
      lib.attrValues (builtins.intersectAttrs (lib.functionArgs (import path)) hostDefs)
    );

  tests = map mkNixTest (
    lib.filter (path: isTest path && runsOnSystem path) (lib.filesystem.listFilesRecursive root)
  );

  # `/`と`.`を`-`へ置き換えるので、`a/b-c.test.nix`と`a-b/c.test.nix`のような別のファイルが同じ名前になり得る。
  # `lib.listToAttrs`は重複した名前の片方を黙って捨てるので、
  # テストが`checks`から消えたことに気付けるように評価を止める。
  duplicateNames = localLib.duplicates.findDuplicates (map (test: test.name) tests);
in
assert lib.assertMsg (
  duplicateNames == [ ]
) "テストの属性名が衝突しています: ${lib.concatStringsSep ", " duplicateNames}";
lib.listToAttrs tests
