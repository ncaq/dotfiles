# テストVMには実機のGPUが無いので、積んでいないものとして宣言します。
# nixpkgsのVMのモジュールは`services.xserver.videoDrivers`を差し替えて、NVIDIAのドライバを無効にします。
# GPUを積んだままの宣言が残ると、Ollamaへの割り当てがドライバの無いホストのものとして評価で止まります。
{ lib, ... }:
{
  local.gpus = lib.mkForce [ ];
}
