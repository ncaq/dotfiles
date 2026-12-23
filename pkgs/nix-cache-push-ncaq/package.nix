# sopsで暗号化されたシークレットから認証トークンを復号して、
# 自分のNixのバイナリキャッシュへ転送するラッパ。
#
# 以下のコマンドを提供する。
#
# - `cachix-push-ncaq`: `secrets/cachix.yaml`で`cachix push ncaq`する
# - `niks3-push-ncaq-public`: `secrets/niks3-public.yaml`で公開のniks3サーバに`niks3 push`する
# - `niks3-push-ncaq-private`: `secrets/niks3-private.yaml`で非公開のniks3サーバに`niks3 push`する
# - `niks3-run-ncaq-{public,private}`: 同じシークレットとサーバを`niks3`が読む環境変数で渡して、
#   引数のコマンドを実行する。`nix-fast-build`のように自分で`niks3 push`を呼ぶものに登録させる
#
# `niks3-{push,run}-ncaq-{public,private}`はどれもTailscale Service経由でniks3へ繋ぐので、
# tailnetの中からしか使えない。
{
  lib,
  haskell,
  localHaskellPackages,
  makeWrapper,
  cachix,
  niks3,
  sops,
  localLib,
}:
let
  source = lib.fileset.toSource {
    root = ./.;
    fileset = lib.fileset.unions [
      ./nix-cache-push-ncaq.cabal
      ./app
      ./src
      ./test
    ];
  };
  package = haskell.lib.compose.overrideCabal { src = source; } (
    localHaskellPackages.callPackage ./cabal2nix.nix { }
  );
  niks3Programs = [
    "niks3-push-ncaq"
    "niks3-run-ncaq"
  ];
  niks3Variants = lib.genAttrs [ "public" "private" ] (
    variant:
    let
      name = "niks3-${variant}";
    in
    {
      # シークレットファイルはsops暗号化済みなので、
      # Nix storeに取り込んでビルド時に解決する。
      secretsFile = ../../secrets + "/${name}.yaml";
      # 接続先はniks3のインスタンスごとに、
      # 静的なAPIトークンを使えるTailscale Service経由の入口にする。
      # インターネット側の入口では静的なAPIトークンをCloudflareのWAFで拒否している(`nixos/host/seminar/niks3.nix`)。
      serverUrl = localLib.niks3TailscaleUrl {
        inherit name;
        inherit (localLib) tailnet;
      };
    }
  );
in
lib.pipe package [
  (haskell.lib.compose.overrideCabal (old: {
    buildTools = (old.buildTools or [ ]) ++ [ makeWrapper ];
    postInstall = (old.postInstall or "") + ''
      # 復号は`sops`に、転送は`cachix`に任せるので、PATHへ足して包む。
      wrapProgram "$out/bin/cachix-push-ncaq" \
        --prefix PATH : ${
          lib.makeBinPath [
            cachix
            sops
          ]
        }

      # 接続先を決めていない`niks3-push-ncaq`と`niks3-run-ncaq`はPATHに出さない。
      # `niks3-run-ncaq`が自分で呼ぶのは`sops`だけだが、
      # 実行するコマンドがPATHから`niks3`を探すこともあるので、同じPATHにする。
      mkdir -p "$out/libexec/nix-cache-push-ncaq"
      ${lib.concatMapStringsSep "\n" (
        program:
        ''
          mv "$out/bin/${program}" "$out/libexec/nix-cache-push-ncaq/${program}"
        ''
        + lib.concatStringsSep "\n" (
          lib.mapAttrsToList (variant: cfg: ''
            makeWrapper "$out/libexec/nix-cache-push-ncaq/${program}" \
              "$out/bin/${program}-${variant}" \
              --set-default NIKS3_PUSH_NCAQ_SECRETS_FILE ${cfg.secretsFile} \
              --set-default NIKS3_PUSH_NCAQ_SERVER_URL ${lib.escapeShellArg cfg.serverUrl} \
              --prefix PATH : ${
                lib.makeBinPath [
                  niks3
                  sops
                ]
              }
          '') niks3Variants
        )
      ) niks3Programs}
    '';
  }))
  haskell.lib.compose.justStaticExecutables
]
