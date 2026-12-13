# baseとPRのNixOSのクロージャを比べて、差分をPRコメントとして投稿するコマンド。
#
# `.github/workflows/check.yml`が`nix run .#nvd-pr-diff`で呼ぶ。
# 入力は全て環境変数で、何が要るかは`src/NvdPrDiff/Target.hs`に書いてある。
#
# 名前の通り元はnvdを呼んでいたが、今は呼ばない。
# nvdは手元のストアにある実体しか比べられず、
# GitHubホステッドのランナへクロージャを取得するとディスクが足りなくなる。
# キャッシュのnarinfoだけで比べるために、nvdと同じ判定を自前で持っている。
# 表示はnvdに揃えているので、手元で`nvd diff`した時と同じように読める。
#
# 比べるものをどう決めるかは`src/NvdPrDiff/Eval.hs`に、
# クロージャの情報の集め方は`src/NvdPrDiff/Cache.hs`に、
# 差分の求め方は`src/NvdPrDiff/Diff.hs`に、
# コメントの形は`src/NvdPrDiff/Markdown.hs`にある。
{
  lib,
  haskell,
  localHaskellPackages,
  makeWrapper,
  gitMinimal,
  nix,
}:
let
  # 動かすものだけをstoreへ入れる。
  # ディレクトリをそのまま渡すと`dist-newstyle`のような作業中のファイルまで付いてくる。
  source = lib.fileset.toSource {
    root = ./.;
    fileset = lib.fileset.unions [
      ./nvd-pr-diff.cabal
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
    # 評価とキャッシュへの問い合わせは外部コマンドに任せるので、PATHへ足して包む。
    # `nix path-info`のJSONの形式を選ぶ`--json-format`は新しいNixにしか無いので、
    # ランナに入っているものに頼らず、ここで固定した版を使う。
    # gitはコミットの解決と取得にしか使わないので、PythonやPerlを連れてこない`gitMinimal`にする。
    # 実行のたびにランナへ取得するクロージャが、`git`より200MB以上小さくなる。
    # GitHubへの投稿は自前でHTTPを叩くので`gh`は要らない。
    postInstall = (old.postInstall or "") + ''
      wrapProgram "$out/bin/nvd-pr-diff" \
        --prefix PATH : ${
          lib.makeBinPath [
            gitMinimal
            nix
          ]
        }
    '';
  }))
  haskell.lib.compose.justStaticExecutables
]
