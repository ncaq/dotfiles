# GnuPGの鍵束の管理を助けるコマンド。
#
# 何を目指しているかは隣の`README.md`に書いてある。
{
  lib,
  haskell,
  localHaskellPackages,
  makeWrapper,
  gnupg,
}:
let
  # 動かすものだけをstoreへ入れる。
  # ディレクトリをそのまま渡すと`dist-newstyle`のような作業中のファイルまで付いてくる。
  source = lib.fileset.toSource {
    root = ./.;
    fileset = lib.fileset.unions [
      ./gpg-earendel.cabal
      ./app
      ./src
      ./test
    ];
  };
  package = haskell.lib.compose.overrideCabal { src = source; } (
    localHaskellPackages.callPackage ./cabal2nix.nix { }
  );
in
lib.pipe package [
  (haskell.lib.compose.overrideCabal (old: {
    buildTools = (old.buildTools or [ ]) ++ [ makeWrapper ];
    # テストは使い捨ての鍵をgpgに作らせて読む。
    testToolDepends = (old.testToolDepends or [ ]) ++ [ gnupg ];
    # 鍵の読み取りはgpgに任せるので、PATHへ足して包む。
    postInstall = (old.postInstall or "") + ''
      wrapProgram "$out/bin/gpg-earendel" \
        --prefix PATH : ${lib.makeBinPath [ gnupg ]}
    '';
  }))
  haskell.lib.compose.justStaticExecutables
]
