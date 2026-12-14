{
  lib,
  pkgs,
  isSmallStorage,
  ...
}:
# ストレージの小さい環境では入れません。
# 使う時はリポジトリのdevShellなどから入れます。
lib.mkIf (!isSmallStorage) {
  # 現状nixが提供するdmdコンパイラはARMをサポートしていないため、
  # x86_64でのみインストールします。
  home.packages =
    with pkgs;
    lib.optionals stdenv.hostPlatform.isx86_64 [
      dmd
    ];
}
