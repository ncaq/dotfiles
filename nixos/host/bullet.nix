{ config, inputs, ... }:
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
    gpus = [ "GB202 [GeForce RTX 5090]" ];
    # ComfyUIとデスクトップも同じGPUを使うが、
    # `docs/vram-policy.md`の通り、1つのモデルにVRAMを使い切らせて入れ替わりで動かす。
    ollama.vramMiB = config.local.gpuVramMiB;
  };
  hardware.nvidia.open = true;
}
