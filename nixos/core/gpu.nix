/**
  ホストが積んでいるGPUを宣言するモジュール。
  仕様は`localLib.gpuSpecs`から名前で引く。
*/
{ lib, localLib, ... }:
{
  options.local.gpus = lib.mkOption {
    type = lib.types.listOf (lib.types.enum (builtins.attrNames localLib.gpuSpecs));
    default = [ ];
    example = [ "GB202 [GeForce RTX 5090]" ];
    description = ''
      ホストが積んでいる、計算を任せるGPUの一覧。
      `lspci`が出すデバイスの名前をそのまま書く。
      `lib/gpu-specs.nix`に登録されているGPUのみ指定可能。

      積んでいることだけを表していて、
      ドライバを有効にしているかどうかは`hardware.nvidia.enabled`などを見る。
    '';
  };
}
