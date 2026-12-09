# このdotfilesの統合チェックを、今のマシンに合った設定の`nix-fast-build`で実行するコマンド。
#
# リポジトリルートの`check.sh`が`nix run .#dotfiles-check`で呼ぶ。
# 評価するflakeの出力の選択や、メモリに合わせたワーカ数の計算のような処理は全てこちらに置く。
{
  lib,
  haskell,
  localHaskellPackages,
  makeWrapper,
  nix-fast-build,
}:
let
  # 動かすものだけをstoreへ入れる。
  # ディレクトリをそのまま渡すと`dist-newstyle`のような作業中のファイルまで付いてくる。
  source = lib.fileset.toSource {
    root = ./.;
    fileset = lib.fileset.unions [
      ./dotfiles-check.cabal
      ./app
      ./src
      ./test
    ];
  };
  package = localHaskellPackages.callCabal2nix "dotfiles-check" source { };
in
lib.pipe package [
  (haskell.lib.compose.overrideCabal (old: {
    buildTools = (old.buildTools or [ ]) ++ [ makeWrapper ];
    # `nix-fast-build`は、利用者の環境のものではなくflake.lockで固定したものを使うので、前へ足す。
    postInstall = (old.postInstall or "") + ''
      wrapProgram "$out/bin/dotfiles-check" \
        --prefix PATH : ${lib.makeBinPath [ nix-fast-build ]}
    '';
  }))
  haskell.lib.compose.justStaticExecutables
]
