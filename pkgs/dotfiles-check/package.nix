# このdotfilesの統合チェックを、今のマシンに合った設定の`nix-fast-build`で実行するコマンド。
# リポジトリルートの`check.sh`が`nix run .#dotfiles-check`で呼ぶ。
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
  # 登録する出力を確かめる`nix path-info --json`に、出力の形式を明示させる。
  # 明示しないと、Nix 2.33以降は登録のたびに非推奨の警告を出して、いずれエラーにする。
  # 形式1は明示しない時と同じ出力なので、読む側は変えなくて良い。
  # 上流の修正の https://github.com/Mic92/nix-fast-build/pull/429 は、
  # `--json-format`を知らない古いNixで動かなくなるので保留されている。
  # このリポジトリが使うNixはどこも新しいので、先に当てる。
  # 上流の呼び出しが変わると`--replace-fail`でビルドが失敗するので、その時に見直せば良い。
  nix-fast-build-json-format = nix-fast-build.overrideAttrs (old: {
    postPatch = (old.postPatch or "") + ''
      substituteInPlace nix_fast_build/upload.py \
        --replace-fail '"false", "--json", *opts.store_args' '"false", "--json", "--json-format", "1", *opts.store_args'
    '';
  });
in
lib.pipe package [
  (haskell.lib.compose.overrideCabal (old: {
    buildTools = (old.buildTools or [ ]) ++ [ makeWrapper ];
    # `nix-fast-build`は、利用者の環境のものではなくflake.lockで固定したものを使うので、前へ足す。
    # `nix-cache-push-ncaq`は、`--push-public`が呼ぶ`niks3-run-ncaq-public`を提供する。
    # `niks3`は、キャッシュ済みとして飛ばした属性の出力と、flakeのinputのソースを登録するのに使う。
    # `NIX_CONFIG`は前へ足すので、利用者が設定した値があれば後ろに残ってそちらが優先される。
    # 公開鍵の行は、nix-daemonに信頼されていないクライアントでは`DotfilesCheck.NixConfig`が取り除く。
    postInstall = (old.postInstall or "") + ''
      wrapProgram "$out/bin/dotfiles-check" \
        --prefix NIX_CONFIG $'\n' ${lib.escapeShellArg nixConfig} \
        --prefix PATH : ${
          lib.makeBinPath [
            niks3
            nix-cache-push-ncaq
            nix-fast-build-json-format
          ]
        }
    '';
  }))
  haskell.lib.compose.justStaticExecutables
]
