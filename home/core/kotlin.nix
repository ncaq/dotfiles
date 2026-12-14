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
    gradle
    kotlin
  ];
}
