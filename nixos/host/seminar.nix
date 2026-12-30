{ inputs, ... }:
{
  imports = with inputs; [
    # `common-cpu-amd`はこれが読み込む。
    nixos-hardware.nixosModules.common-cpu-amd-pstate
    nixos-hardware.nixosModules.common-gpu-amd
    nixos-hardware.nixosModules.common-gpu-nvidia-nonprime
    nixos-hardware.nixosModules.common-pc-ssd

    ../server
    ../microvm
    ../ollama

    ./seminar
  ];
  local = {
    cpuTarget = "AMD Ryzen 5 7600 6-Core Processor";
    gpus = [ "TU106 [GeForce GTX 1650]" ];
  };
}
