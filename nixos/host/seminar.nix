{ inputs, ... }:
{
  imports = with inputs; [
    nixos-hardware.nixosModules.common-cpu-amd
    nixos-hardware.nixosModules.common-cpu-amd-pstate
    nixos-hardware.nixosModules.common-gpu-amd
    nixos-hardware.nixosModules.common-pc
    nixos-hardware.nixosModules.common-pc-ssd

    ../native-linux
    ../isolate
    ../container
    ../microvm

    ../server

    ../ollama

    ./seminar
  ];
  local.cpuTarget = "AMD Ryzen 5 7600 6-Core Processor";
}
