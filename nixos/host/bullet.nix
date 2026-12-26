{ inputs, ... }:
{
  imports = with inputs; [
    # `common-cpu-amd`はこれが読み込む。
    nixos-hardware.nixosModules.common-cpu-amd-pstate
    nixos-hardware.nixosModules.common-gpu-nvidia-nonprime
    nixos-hardware.nixosModules.common-pc-ssd

    ../desktop
    ../gaming
    ../ollama

    ./bullet
  ];
  local = {
    cpuTarget = "AMD Ryzen 9 9950X3D 16-Core Processor";
  };
  hardware.nvidia.open = true;
}
