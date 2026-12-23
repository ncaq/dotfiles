# GnuPGの鍵束の管理を助けるコマンド。
{
  lib,
  haskell,
  localHaskellPackages,
  localLib,
  testers,
  makeWrapper,
  gh,
  gnupg,
  pinentry-curses,
  pinentry-qt,
}:
let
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
    # pinentryは主鍵のパスフレーズを聞くのに使う。
    # 普段の環境にはpinentryを入れていないので、ここで揃える。
    # `--pinentry`で他のものを選べるように、gpgとは違って後ろへ足す。
    # `gh`は公開鍵をGitHubへ配るのに使う。
    # 認証を済ませた普段のものがあればそれを使うように、後ろへ足す。
    # `keybase`は常駐しているサービスと同じ版でないと話せないので、ここでは揃えずに普段のものを使う。
    postInstall = (old.postInstall or "") + ''
      wrapProgram "$out/bin/gpg-earendel" \
        --prefix PATH : ${lib.makeBinPath [ gnupg ]} \
        --suffix PATH : ${
          lib.makeBinPath [
            pinentry-qt
            pinentry-curses
            gh
          ]
        }
    '';
  }))
  haskell.lib.compose.justStaticExecutables
  (
    package:
    package.overrideAttrs (old: {
      passthru = (old.passthru or { }) // {
        tests = (old.passthru.tests or { }) // {
          nixos = import ./nixos-test.nix { inherit localLib testers; };
        };
      };
    })
  )
]
