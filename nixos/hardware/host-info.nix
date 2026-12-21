# `hardware`層を読み込んだことを示す。
# `nixos/mk-nixos-system.nix`がhome-managerへ`hasHardware`として渡し、
# `home/default.nix`が`home/hardware/`を読み込むかを決める。
{
  local.hardware = true;
}
