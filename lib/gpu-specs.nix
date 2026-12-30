/**
  GPUごとの、評価時に固定値で要る仕様の表。

  型: { <lspciの名前> = { pciId, architecture, cudaCapability, vramMiB }; }

  載せるのは、推論や生成などの計算を任せるGPUだけにする。
  内蔵GPUはVRAMがメインメモリからの間借りで、
  量が何を載せられるかの目安にならないので載せない。
*/
{ lib }:
let
  mkSpec =
    {
      # `lspci -nn`が出す`ベンダID:デバイスID`。
      # 名前はpci.idsの更新で変わり得るので、変わらないIDも残す。
      pciId,
      # NVIDIAが付けている世代の名前。
      architecture,
      # CUDAのcompute capability。
      # 使える演算やデータ型を調べる時の手がかりとして書いている。
      # nixpkgsの`cudaCapabilities`には渡さない。
      # 渡すとstoreパスが変わって、CUDAチームのキャッシュ(`nix-caches.nix`)に当たらなくなる。
      cudaCapability,
      # ドライバが報告する全体の量。
      # 製品としての公称の容量より少ないことがある。
      # デスクトップの描画なども使うので、全てを推論に回せるとは限らない。
      vramMiB,
    }:
    assert lib.assertMsg (
      builtins.match "[0-9a-f]{4}:[0-9a-f]{4}" pciId != null
    ) "gpu-specs: `${pciId}`は`lspci -nn`の`ベンダID:デバイスID`の形ではありません";
    {
      inherit
        pciId
        architecture
        cudaCapability
        vramMiB
        ;
    };
in
# キーは`lspci`が出すデバイスの名前の文字列そのまま。
# `nvidia-smi`の名前と違ってチップの名前も入るので、
# 同じ製品名でチップが違うものを区別できる。
# GTX 1650にはTU117やTU106のものがある。
#
# 基本的に世代の新しい順に並べる。
{
  "GB202 [GeForce RTX 5090]" = mkSpec {
    pciId = "10de:2b85";
    architecture = "Blackwell";
    cudaCapability = "12.0";
    vramMiB = 32607;
  };

  # 玄人志向の`GTX1650 EX-1 Click OC PLUS`。メモリはGDDR6。
  # 補助電源を繋がないと、ファームウェアの段階で止まって画面も出ない。
  # 差込口は映像端子から一番遠い端にあって見付けにくい。
  "TU106 [GeForce GTX 1650]" = mkSpec {
    pciId = "10de:1f0a";
    architecture = "Turing";
    cudaCapability = "7.5";
    vramMiB = 4096;
  };
}
