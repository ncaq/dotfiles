{
  lib,
  pkgs,
  isSmallStorage,
  ...
}:
{
  home.packages = [
    pkgs.graphviz
  ]
  # plantumlはJDKを引き連れて大きいので、ストレージの小さい環境では入れません。
  ++ lib.optional (!isSmallStorage) pkgs.plantuml;
}
