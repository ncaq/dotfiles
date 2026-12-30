/**
  ホストが積んでいるGPUを宣言するモジュール。
  仕様は`localLib.gpuSpecs`から名前で引く。
*/
{
  lib,
  config,
  localLib,
  ...
}:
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

  options.local.gpuVramMiB = lib.mkOption {
    type = lib.types.ints.unsigned;
    readOnly = true;
    default = lib.foldl' lib.max 0 (map (name: localLib.gpuSpecs.${name}.vramMiB) config.local.gpus);
    defaultText = lib.literalMD "`local.gpus`の中で最も多いVRAMの量。GPUが無ければ0";
    description = ''
      ホストが積んでいるGPUの、1枚あたりのVRAMの量の最大値。
      1つのモデルを複数のGPUへ分けて載せることは考えないので、合計にはしない。
    '';
  };
}
