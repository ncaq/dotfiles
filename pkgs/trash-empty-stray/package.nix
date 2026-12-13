# `trash-empty --all-users`が見つけられないゴミ箱を探して掃除するコマンド。
#
# 同じディレクトリの`module.nix`が定義する`trash-empty-stray.service`から呼ばれる。
# 何を探してどう掃除するかは`src/TrashEmptyStray/Cli.hs`に書いてある。
{
  lib,
  haskell,
  localHaskellPackages,
  makeWrapper,
  runCommand,
  localLib,
  testers,
  trash-cli,
  util-linux,
}:
let
  # 動かすものだけをstoreへ入れる。
  # ディレクトリをそのまま渡すと`dist-newstyle`のような作業中のファイルまで付いてくる。
  source = lib.fileset.toSource {
    root = ./.;
    fileset = lib.fileset.unions [
      ./trash-empty-stray.cabal
      ./app
      ./src
      ./test
    ];
  };
  package = haskell.lib.compose.overrideCabal { src = source; } (
    localHaskellPackages.callPackage ./cabal2nix.nix { }
  );
  # テストと実行時に呼ぶコマンドを足したもの。
  wrapped = haskell.lib.compose.overrideCabal (old: {
    buildTools = (old.buildTools or [ ]) ++ [ makeWrapper ];
    # 期限の判定は`trash-empty`に任せるので、テストでも実物を呼ぶ。
    testToolDepends = (old.testToolDepends or [ ]) ++ [ trash-cli ];
    # `sweep`は実行ファイル自身を`clean-here`として起動するので、テストでもビルドした実物を呼ぶ。
    # cabalは`build-tool-depends`に書いた自分の実行ファイルをPATHへ入れるが、
    # nixpkgsの`Setup`でのビルドでは入らないので、ここで足す。
    preCheck = (old.preCheck or "") + ''
      export PATH="$PWD/dist/build/trash-empty-stray:$PATH"
    '';
    # 期限切れのエントリを消すのは`trash-empty`に、
    # ゴミ箱の所有者の権限へ落とすのは`setpriv`に任せるので、PATHへ足して包む。
    postInstall = (old.postInstall or "") + ''
      wrapProgram "$out/bin/trash-empty-stray" \
        --prefix PATH : ${
          lib.makeBinPath [
            trash-cli
            util-linux
          ]
        }
    '';
  }) package;
  # sandwichのテストの実行ファイルも入れたビルド。下の`testSuite`が中身を取り出す。
  # 配るものにテストの実行ファイルを入れないように、別のderivationにする。
  withTestExecutable = haskell.lib.compose.overrideCabal (old: {
    # テストは配るもののビルドが実行するので、ここではビルドするだけにする。
    # `doCheck`を偽にすると、テストの実行ファイルがビルドされなくなる。
    checkPhase = ":";
    postInstall = (old.postInstall or "") + ''
      install -D --target-directory="$out/bin" dist/build/trash-empty-stray-test/trash-empty-stray-test
    '';
  }) package;
  # sandwichのテストの実行ファイルだけを持つパッケージ。
  # 権限を落とす場面のテストは、一般ユーザとして走る`checkPhase`では保留になる。
  # `nixos-test.nix`がこれをコンテナの中でrootとして走らせる。
  #
  # テストの実行ファイルだけを取り出すのは、
  # 上のビルドが持つ`trash-empty-stray`が、テストのマシンで配るものと名前がぶつからないようにするため。
  # ぶつかると、テストが呼ぶ`trash-empty-stray`が配るものだとは限らなくなる。
  testSuite = runCommand "trash-empty-stray-test-suite" { } ''
    install -D --target-directory="$out/bin" ${withTestExecutable}/bin/trash-empty-stray-test
  '';
in
lib.pipe wrapped [
  haskell.lib.compose.justStaticExecutables
  # 配るもののstoreパスに関わらないように、`checkPhase`ではなく`passthru.tests`に置く。
  (
    package:
    package.overrideAttrs (old: {
      passthru = (old.passthru or { }) // {
        inherit testSuite;
        tests = (old.passthru.tests or { }) // {
          nixos = import ./nixos-test.nix { inherit localLib testers; };
        };
      };
    })
  )
]
