# Gitリポジトリをcloneして、安全な時だけfast-forwardで更新するコマンド。
#
# 隣の`home-module.nix`のhome-managerモジュールが、
# 購読する全てのリポジトリを並べた設定ファイルを渡して1回だけ呼ぶ。
# 並列の実行と、名前解決を待つのも、このコマンドの中で行う。
# Gitの操作は`git`コマンドに任せるので、PATHへ足して包む。
{
  lib,
  haskell,
  localHaskellPackages,
  makeWrapper,
  git,
}:
let
  # 動かすものだけをstoreへ入れる。
  # ディレクトリをそのまま渡すと`dist-newstyle`のような作業中のファイルまで付いてくる。
  source = lib.fileset.toSource {
    root = ./.;
    fileset = lib.fileset.unions [
      ./git-repo-subscribe.cabal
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
    # テストは一時ディレクトリに実際のリポジトリを作って確かめる。
    testToolDepends = (old.testToolDepends or [ ]) ++ [ git ];
    postInstall = (old.postInstall or "") + ''
      wrapProgram "$out/bin/git-repo-subscribe" \
        --prefix PATH : ${lib.makeBinPath [ git ]}
    '';
  }))
  haskell.lib.compose.justStaticExecutables
]
