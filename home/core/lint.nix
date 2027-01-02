# 言語を問わずにリポジトリ全体を検査するパッケージ。
# 特定の言語や形式だけを検査するものは、それぞれのモジュールに書きます。
{ pkgs, ... }:
{
  home.packages = with pkgs; [
    editorconfig-checker
    typos
  ];
}
