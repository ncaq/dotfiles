# このdotfilesの統合チェックを、今のマシンに合った設定の`nix-fast-build`で実行するコマンド。
# リポジトリルートの`check.sh`が`nix run .#dotfiles-check`で呼ぶ。
{
  lib,
  flakeNixConfig,
  haskell,
  localHaskellPackages,
  makeWrapper,
  nix-cache-push-ncaq,
  nix-eval-jobs,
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
  # 評価のワーカにGCをさせる。
  # 上流は起動時に環境変数`GC_DONT_GC`を必ず設定して、GCの代わりにワーカの作り直しでメモリを返している。
  # 小さな属性が大量にある時には向いているが、
  # このリポジトリはホストの構成が属性1つで数GiBを確保するので、
  # 属性の評価の途中で出たゴミを返せないと、生きているデータの1.5倍ほどのメモリを使う。
  # seminarの構成の評価は、GCをさせないと約8.2GiBで、させると約5.4GiBだった。
  # 引き換えに、属性1つの評価は1割ほど遅くなり、seminarの構成は17.2秒が18.8秒になった。
  # 全体が速くなるのは、予算に収まらないワーカが止められてやり直していた、メモリに余裕が無い環境だけである。
  # メモリが余っている環境では、GCの分だけ全体も少し遅くなる。
  # bdwgcは値に関わらず`GC_DONT_GC`があるだけでGCを止めるので、環境変数では上書きできない。
  # 上流の行が変わると`--replace-fail`でビルドが失敗するので、その時に見直せば良い。
  nix-eval-jobs-gc = nix-eval-jobs.overrideAttrs (old: {
    postPatch = (old.postPatch or "") + ''
      substituteInPlace src/nix-eval-jobs.cc \
        --replace-fail 'setenv("GC_DONT_GC", "1", 1);' ""
    '';
  });
  # 上の2つのパッチを両方当てた、ラッパが呼ぶ`nix-fast-build`。
  # パッチごとに束縛を分けているのは、
  # 上流が片方を取り込んでその束縛を消す時に、もう片方まで一緒に外さないため。
  nix-fast-build-patched = nix-fast-build-json-format.override { nix-eval-jobs = nix-eval-jobs-gc; };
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
            nix-fast-build-patched
          ]
        }
    '';
  }))
  haskell.lib.compose.justStaticExecutables
]
