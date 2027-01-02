{ pkgs, ... }:
{
  home.packages = with pkgs; [
    _7zz # 本家の7-Zip。コマンド名は`7zz`。
    bzip2
    gzip
    lbzip2
    mozlz4a # Firefoxが設定の保存に使う`.mozlz4`を展開します。
    patool
    pigz
    pixz
    unrar-free
    unzip
    xz
    zstd
  ];
}
