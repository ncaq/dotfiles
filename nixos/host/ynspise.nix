{
  imports = [ ./ynspise ];
  # seminarの上で動くので、seminarと同じCPU。
  # 食い違っていないかは`nixos/host/seminar/ynspise.nix`が確かめる。
  local.cpuTarget = "AMD Ryzen 5 7600 6-Core Processor";
}
