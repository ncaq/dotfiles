# この層の前提になる層。
# ホストがこの層を読み込めば前提の層も読み込まれるので、ホストには書かなくて良い。
# 仕組みは`nixos/README.md`に書いている。
#
# OllamaはNixOS Containerの中で動かすので、コンテナの層を前提にする。
{
  imports = [ ../container ];
}
