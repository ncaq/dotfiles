# Nix言語の編集・開発を補助するパッケージ。
{
  lib,
  pkgs,
  isSmallStorage,
  ...
}:
# ストレージの小さい環境では入れません。
# 使う時はリポジトリのdevShellなどから入れます。
lib.mkIf (!isSmallStorage) {
  home.packages = with pkgs; [
    cachix
    hydra-check # Hydraでのビルド状況を調べます。
    # sopsで暗号化されたシークレットから認証トークンを復号して、
    # 自分のバイナリキャッシュへ転送するラッパ。
    # `cachix-push-ncaq`と`niks3-{push,run}-ncaq-{public,private}`を提供します。
    nix-cache-push-ncaq
    nix-diff
    nix-fast-build
    nix-init
    nix-output-monitor # ビルドの進捗を見やすく表示します。
    nix-tree # 依存関係とクロージャのサイズを対話的に調べます。
    nix-update
    nixfmt
    nixpkgs-review # nixpkgsのPRの影響を受けるパッケージをまとめてビルドします。
    nvd
    update-nix-fetchgit
  ];
}
