# このdotfilesの統合チェックを、今のマシンに合った設定の`nix-fast-build`で実行するコマンド。
#
# リポジトリルートの`check.sh`が`nix run .#dotfiles-check`で呼ぶ。
# 評価するflakeの出力の選択や、メモリに合わせたワーカ数の計算のような処理は全てこちらに置く。
{
  lib,
  flakeNixConfig,
  haskell,
  localHaskellPackages,
  makeWrapper,
  nix-cache-push-ncaq,
  nix-fast-build,
  niks3,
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
  package = haskell.lib.compose.overrideCabal { src = source; } (
    localHaskellPackages.callPackage ./cabal2nix.nix { }
  );
  # flakeの`nixConfig`のsubstituterと公開鍵を、`nix.conf`の書式の行にしたもの。
  # `check.sh`の`nix run`は`nixConfig`を自分のプロセスにだけ適用するので、
  # 子の`nix-fast-build`と、それが起動する`nix-eval-jobs`と`nix build`には届かない。
  # どれも環境変数`NIX_CONFIG`を読むので、これで同じsubstituterを使わせる。
  nixConfig = lib.concatMapStringsSep "\n" (name: "${name} = ${toString flakeNixConfig.${name}}") [
    "extra-substituters"
    "extra-trusted-public-keys"
  ];
in
lib.pipe package [
  (haskell.lib.compose.overrideCabal (old: {
    buildTools = (old.buildTools or [ ]) ++ [ makeWrapper ];
    # `nix-fast-build`は、利用者の環境のものではなくflake.lockで固定したものを使うので、前へ足す。
    # `nix-cache-push-ncaq`は、`--push-public`が呼ぶ`niks3-run-ncaq-public`を提供する。
    # `niks3`は、キャッシュ済みとして飛ばした属性の出力と、flakeのinputのソースを登録するのに使う。
    # `NIX_CONFIG`は前へ足すので、利用者が設定した値があれば後ろに残ってそちらが優先される。
    postInstall = (old.postInstall or "") + ''
      wrapProgram "$out/bin/dotfiles-check" \
        --prefix NIX_CONFIG $'\n' ${lib.escapeShellArg nixConfig} \
        --prefix PATH : ${
          lib.makeBinPath [
            niks3
            nix-cache-push-ncaq
            nix-fast-build
          ]
        }
    '';
  }))
  haskell.lib.compose.justStaticExecutables
]
