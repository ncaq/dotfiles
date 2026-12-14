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
    # gccを優先。`cc`, `c++`コマンドはgccのものになる。
    (lib.hiPrio gcc)
    (lib.lowPrio clang)

    autoconf
    automake
    cmake
    gdb
    libgcc
    libgccjit
    libllvm
    lldb
  ];
}
