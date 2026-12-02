# ComfyUI本体のSeedVR2で長尺動画をチャンクごとにアップスケールして保存するノード。
#
# 本体のSeedVR2はノードの組み合わせで使う作りで、
# 公式の動画テンプレートは全フレームをIMAGEのテンソルとしてRAMへ展開してから受け渡す。
# 4K出力では1フレームで約100MBになり、長尺動画ではOOM Killerに殺される。
# このノードは動画を`chunk_frames`ずつ読み、
# 公式テンプレートと同じ順に本体のノードを呼んでアップスケールし、
# 書き出してから次のチャンクへ進む。
# RAMの使用量はチャンクの大きさだけで決まり、動画の長さに依存しない。
#
# 1つのチャンクの中の処理は公式の動画テンプレートと同じで、
# リサイズ、前処理、VAEエンコード、latentの時間方向の分割、
# 条件付け、1ステップのサンプリング、分割したlatentの合成、
# VAEデコード、後処理の順に進む。
# latentの分割はVRAMに収めるためのもので、
# 分割の大きさは`sampling_frames`が0なら本体が空きVRAMから決める。
#
# チャンクの境界は`chunk_overlap`フレームだけ重ねて読み、
# 両方のチャンクで処理した結果を混ぜてつなぐ。
# 読み書きとつなぎ方は`chunked_video.py`にある。
#
# OUTPUT_NODE = TrueかつRETURN_TYPES = ()で、出力は自身がファイルへ書き出す。
# 出力はSVT-AV1の10-bitロスレスのWebMで、元動画の音声も入れる。
#
# 汎用ノードGetVideoSize(VIDEOから幅と高さを取得)も同梱する。
# ワークフロー側で元動画の比率から出力解像度を自動計算するために使う。
#
# 本体の`comfy`と`comfy_extras`と`nodes`には型注釈がほとんど無く、
# 呼ぶだけでstrictのUnknown系が出る。
# 上流に型が付くまではこのファイルでだけ落とす。
# pyright: reportUnknownArgumentType=none
# pyright: reportUnknownMemberType=none
# pyright: reportUnknownVariableType=none
import logging
import os
from pathlib import Path
from typing import Any

import comfy.model_management
import folder_paths
import nodes
import numpy as np
import torch
from comfy.model_management import throw_exception_if_processing_interrupted
from comfy_extras.nodes_seedvr import (
    SeedVR2Conditioning,
    SeedVR2PostProcessing,
    SeedVR2Preprocess,
    SeedVR2TemporalChunk,
    SeedVR2TemporalMerge,
)
from numpy.typing import NDArray

from .core.chunked_video import (
    Chunk,
    ChunkStitcher,
    LosslessAv1Writer,
    probe,
    read_chunks,
    video_suffix,
)

logger = logging.getLogger(__name__)

# リサイズをGPUで行う時に一度に送るフレーム数。
# 4Kでも1フレーム約100MBなので、この程度ならVRAMを圧迫しない。
resize_batch_frames = 8

# 本体の後処理へ一度に渡すフレーム数。
postprocess_batch_frames = 8


def resize(frames: torch.Tensor, width: int, height: int) -> torch.Tensor:
    """`(フレーム数, 高さ, 幅, 3)`のフレームを目標の寸法へリサイズする。

    公式テンプレートの`ResizeImageMaskNode`のlanczosは、
    PILを通すために8-bitへ丸めてしまう。
    10-bitの元動画の階調を残すため、
    浮動小数点のままbicubicで補間する。
    縮小する時にも折り返しが出ないようantialiasを付ける。
    """
    device = comfy.model_management.get_torch_device()
    resized = torch.empty((frames.shape[0], height, width, 3), dtype=torch.float32)
    for start in range(0, frames.shape[0], resize_batch_frames):
        batch = frames[start : start + resize_batch_frames].to(device).movedim(-1, 1)
        scaled = torch.nn.functional.interpolate(
            batch,
            size=(height, width),
            mode="bicubic",
            align_corners=False,
            antialias=True,
        )
        resized[start : start + resize_batch_frames] = (
            scaled.clamp(0, 1).movedim(1, -1).cpu()
        )
    return resized


def upscale_chunk(
    model: Any,
    vae: Any,
    frames: NDArray[np.float32],
    width: int,
    height: int,
    seed: int,
    color_correction: str,
    sampling_frames: int,
    sampling_overlap: int,
) -> NDArray[np.float32]:
    """1つのチャンクを公式の動画テンプレートと同じ順に本体のノードへ通す。

    本体のノードはV3の`io.ComfyNode`なので、
    クラスメソッドの`execute`を直接呼んで`NodeOutput.args`から結果を取る。
    """
    resized = resize(torch.from_numpy(frames), width, height)
    padded = SeedVR2Preprocess.execute(resized_images=resized).args[0]
    latent = {"samples": vae.encode(padded)}
    del padded
    chunking_mode: dict[str, object] = (
        {"chunking_mode": "auto"}
        if sampling_frames == 0
        else {"chunking_mode": "manual", "frames_per_chunk": sampling_frames}
    )
    windows, overlap = SeedVR2TemporalChunk.execute(
        latent=latent,
        temporal_overlap=sampling_overlap,
        chunking_mode=chunking_mode,
    ).args
    del latent
    sampled: list[dict[str, torch.Tensor]] = []
    for window in windows:
        throw_exception_if_processing_interrupted()
        positive, negative = SeedVR2Conditioning.execute(
            model=model, vae_conditioning=window
        ).args
        # 公式テンプレートのKSamplerと同じく、1ステップ、cfg 1、euler、simple。
        sampled.append(
            nodes.common_ksampler(
                model, seed, 1, 1.0, "euler", "simple", positive, negative, window
            )[0]
        )
    del windows
    merged = SeedVR2TemporalMerge.execute(
        latents=sampled, temporal_overlap=[overlap]
    ).args[0]
    del sampled
    decoded = vae.decode(merged["samples"])
    del merged
    decoded = decoded.reshape(-1, *decoded.shape[-3:])
    # 後処理はチャンク全体の複製を何枚も作るので、
    # 4Kでまとめて渡すとそれだけでRAMを数十GB使う。
    # 4-Dの入力では色補正も切り落としもフレームごとに独立しているので、
    # 数フレームずつ渡して結果を詰めても同じ出力になる。
    output = np.empty((frames.shape[0], height, width, 3), dtype=np.float32)
    for start in range(0, frames.shape[0], postprocess_batch_frames):
        end = min(start + postprocess_batch_frames, frames.shape[0])
        part = SeedVR2PostProcessing.execute(
            images=decoded[start:end],
            original_resized_images=resized[start:end],
            color_correction_method=color_correction,
        ).args[0]
        expected_shape = (end - start, height, width, 3)
        if tuple(part.shape) != expected_shape:
            raise RuntimeError(
                f"SeedVR2 returned shape {tuple(part.shape)}, expected {expected_shape}"
            )
        output[start:end] = part.float().cpu().numpy()
    return output


class GetVideoSize:
    @classmethod
    def INPUT_TYPES(cls) -> dict[str, object]:
        return {"required": {"video": ("VIDEO",)}}

    RETURN_TYPES = ("INT", "INT")
    RETURN_NAMES = ("width", "height")
    FUNCTION = "get_size"
    CATEGORY = "video"

    def get_size(self, video: Any) -> tuple[int, int]:
        return video.get_dimensions()


class SeedVR2StreamingVideoUpscaler:
    @classmethod
    def INPUT_TYPES(cls) -> dict[str, object]:
        return {
            "required": {
                "video": ("VIDEO",),
                "model": ("MODEL",),
                "vae": ("VAE",),
                "seed": ("INT", {"default": 42, "min": 0, "max": 2**64 - 1}),
                "output_width": (
                    "INT",
                    {"default": 3840, "min": 16, "max": 16384, "step": 2},
                ),
                "output_height": (
                    "INT",
                    {"default": 2160, "min": 16, "max": 16384, "step": 2},
                ),
                "color_correction": (
                    ["lab", "wavelet", "adain", "none"],
                    {"default": "lab"},
                ),
                # 一度にRAMへ読むフレーム数。
                # 本体のSeedVR2は4n+1フレームを単位に扱う。
                "chunk_frames": (
                    "INT",
                    {"default": 49, "min": 5, "max": 16384, "step": 4},
                ),
                # チャンクの境界で重ねて読み、混ぜるフレーム数。
                "chunk_overlap": ("INT", {"default": 4, "min": 0, "max": 64}),
                # 1回のサンプリングに渡すフレーム数。0なら本体が空きVRAMから決める。
                "sampling_frames": ("INT", {"default": 0, "min": 0, "max": 16384}),
                # サンプリングの単位の間で重ねるlatentのフレーム数。
                "sampling_overlap": ("INT", {"default": 1, "min": 0, "max": 16}),
                "filename_prefix": ("STRING", {"default": "seedvr2"}),
                # SVT-AV1 4.1.0はプリセット11以上のロスレスで、
                # デコードできないストリームを出力する。
                "preset": ("INT", {"default": 4, "min": 0, "max": 10}),
            }
        }

    RETURN_TYPES = ()
    FUNCTION = "upscale"
    CATEGORY = "video"
    OUTPUT_NODE = True

    def upscale(
        self,
        video: Any,
        model: Any,
        vae: Any,
        seed: int,
        output_width: int,
        output_height: int,
        color_correction: str,
        chunk_frames: int,
        chunk_overlap: int,
        sampling_frames: int,
        sampling_overlap: int,
        filename_prefix: str,
        preset: int,
    ) -> dict[str, object]:
        source = video.get_stream_source()
        if not isinstance(source, (str, os.PathLike)):
            raise TypeError("SeedVR2 streaming requires a video backed by a file")
        source_path = os.fspath(source)
        if output_width % 2 != 0 or output_height % 2 != 0:
            raise ValueError(
                f"output size must be even, got {output_width}x{output_height}"
            )
        if (chunk_frames - 1) % 4 != 0:
            raise ValueError(f"chunk_frames must be 4n+1, got {chunk_frames}")
        if sampling_frames != 0 and (sampling_frames - 1) % 4 != 0:
            raise ValueError(
                f"sampling_frames must be 0 or 4n+1, got {sampling_frames}"
            )

        output_dir, filename, counter, subfolder, _ = folder_paths.get_save_image_path(
            filename_prefix,
            folder_paths.get_output_directory(),
            output_width,
            output_height,
        )
        output_name = f"{filename}_{counter:05}_{video_suffix}"
        output_path = Path(output_dir) / output_name
        partial_path = (
            Path(output_dir) / f"{filename}_{counter:05}_.partial{video_suffix}"
        )

        stitcher = ChunkStitcher(chunk_overlap)
        written = 0
        try:
            # 元動画の音声が出力へ入れられない形式なら、
            # 重い推論を始める前に書き出しの準備で失敗させる。
            with LosslessAv1Writer(
                os.fspath(partial_path),
                source_path,
                probe(source_path),
                output_width,
                output_height,
                preset,
            ) as writer:
                for chunk in read_chunks(source_path, chunk_frames, chunk_overlap):
                    throw_exception_if_processing_interrupted()
                    upscaled = upscale_chunk(
                        model,
                        vae,
                        chunk.frames,
                        output_width,
                        output_height,
                        seed,
                        color_correction,
                        sampling_frames,
                        sampling_overlap,
                    )
                    ready = stitcher.push(Chunk(upscaled, chunk.pts))
                    writer.write(ready)
                    written += len(ready.pts)
                    logger.info("SeedVR2 streaming upscale wrote %d frames", written)
                    # ループ変数は次の周回で上書きされるまで残るので、
                    # 書き終えたアップスケールの結果を次のチャンクの推論中に持ち越さない。
                    del chunk, upscaled, ready
                tail = stitcher.finish()
                if tail is not None:
                    writer.write(tail)
            os.replace(partial_path, output_path)
        except BaseException:
            partial_path.unlink(missing_ok=True)
            raise

        return {
            "ui": {
                "gifs": [
                    {
                        "filename": output_name,
                        "subfolder": subfolder,
                        "type": "output",
                        "format": "video/webm",
                    }
                ]
            }
        }


NODE_CLASS_MAPPINGS: dict[str, type[GetVideoSize | SeedVR2StreamingVideoUpscaler]] = {
    "GetVideoSize": GetVideoSize,
    "SeedVR2StreamingVideoUpscaler": SeedVR2StreamingVideoUpscaler,
}
NODE_DISPLAY_NAME_MAPPINGS: dict[str, str] = {
    "GetVideoSize": "Get Video Size",
    "SeedVR2StreamingVideoUpscaler": "SeedVR2 Streaming Video Upscaler",
}
