{
  lib,
  pkgs,
  isClient,
  isWSL,
  ...
}:
# EmacsのGUIで日本語を入力する環境だけで入れます。
# クライアントPCではfcitx5(`home/client/fcitx5.nix`)と並べて使い、
# WSLではWSLgのEmacsでこれだけを使います。
lib.mkIf (isClient || isWSL) {
  home.packages = with pkgs; [
    # Emacsのmozc.elが変換サーバと話すための`mozc_emacs_helper`。
    # nixpkgs 26.11で`mozc`から`emacs-mozc`へ分かれた。
    # ヘルパは変換サーバのパスをビルド時に埋め込んでいて、
    # 動いているサーバの実行ファイルがそのパスと違うと繋がない。
    # fcitx5-mozc-utが起動するのと同じUT辞書入りのサーバを指すようにビルドする。
    (emacs-mozc.override { mozc = mozc-ut; })
  ];
}
