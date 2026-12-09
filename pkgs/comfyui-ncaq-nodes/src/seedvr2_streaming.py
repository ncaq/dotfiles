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
# チャンクの境界は`chunk_overlap`フレームだけ重ねて読み、
# 両方のチャンクで処理した結果を混ぜてつなぐ。
# 読み書きとつなぎ方は`core/chunked_video.py`にある。
#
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
from collections.abc import Sequence
from dataclasses import dataclass
from itertools import batched
from typing import Final

import comfy.model_management
import nodes
import numpy as np
import torch
from comfy.comfy_types import IO, ComfyNodeABC, InputTypeDict
from comfy.model_management import throw_exception_if_processing_interrupted
from comfy.model_patcher import ModelPatcher
from comfy.sd import VAE
from comfy_api.latest import Input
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
    Frame,
    lossless_av1_writer,
    probe,
    read_chunks,
    write_processed,
)
from .core.lossless_av1 import require_even_dimensions
from .video_output import VideoResult, reserve_video_output, video_result, writing

logger = logging.getLogger(__name__)

# リサイズをGPUで行う時に一度に送るフレーム数。
# 4Kでも1フレーム約100MBなので、この程度ならVRAMを圧迫しない。
RESIZE_BATCH_FRAMES: Final = 8

# 本体の後処理へ一度に渡すフレーム数。
POSTPROCESS_BATCH_FRAMES: Final = 8

type Latent = dict[str, torch.Tensor]


@dataclass(frozen=True)
class UpscaleSettings:
    """1つのチャンクのアップスケールの仕方。動画全体で変わらない。"""

    width: int
    height: int
    seed: int
    color_correction: str
    # 1回のサンプリングに渡すフレーム数。0なら本体が空きVRAMから決める。
    sampling_frames: int
    # サンプリングの単位の間で重ねるlatentのフレーム数。
    sampling_overlap: int


def resize(
    frames: Sequence[NDArray[np.float32]], width: int, height: int
) -> torch.Tensor:
    """`(高さ, 幅, 3)`のフレームの並びを、目標の寸法の`(フレーム数, 高さ, 幅, 3)`にする。

    公式テンプレートの`ResizeImageMaskNode`のlanczosは、
    PILを通すために8-bitへ丸めてしまう。
    10-bitの元動画の階調を残すため、
    浮動小数点のままbicubicで補間する。
    縮小する時にも折り返しが出ないようantialiasを付ける。
    """
    device = comfy.model_management.get_torch_device()
    # 結果を入れる場所を先に確保して、少しずつ埋める。
    # まとまりごとの結果を並べてから連結すると、連結する時に全体の複製が要る。
    resized = torch.empty((len(frames), height, width, 3), dtype=torch.float32)
    # フレーム数は割り切れるとは限らないので、最後のまとまりが短くなるのを許す。
    for index, batch in enumerate(batched(frames, RESIZE_BATCH_FRAMES, strict=False)):
        start = index * RESIZE_BATCH_FRAMES
        scaled = torch.nn.functional.interpolate(
            torch.from_numpy(np.stack(batch)).to(device).movedim(-1, 1),
            size=(height, width),
            mode="bicubic",
            align_corners=False,
            antialias=True,
        )
        resized[start : start + len(batch)] = scaled.clamp(0, 1).movedim(1, -1).cpu()
    return resized


def encode_latent(vae: VAE, resized: torch.Tensor) -> Latent:
    """リサイズしたフレームを前処理してVAEでlatentにする。"""
    padded: torch.Tensor = SeedVR2Preprocess.execute(resized_images=resized).args[0]
    samples: torch.Tensor = vae.encode(padded)
    return {"samples": samples}


def sample_latent(
    model: ModelPatcher, latent: Latent, settings: UpscaleSettings
) -> Latent:
    """latentを時間方向に分けて1ステップずつサンプリングし、1つに合成する。

    分割はVRAMに収めるためのものである。
    """
    chunking_mode: dict[str, object] = (
        {"chunking_mode": "auto"}
        if settings.sampling_frames == 0
        else {"chunking_mode": "manual", "frames_per_chunk": settings.sampling_frames}
    )
    windows: Sequence[Latent]
    overlap: int
    windows, overlap = SeedVR2TemporalChunk.execute(
        latent=latent,
        temporal_overlap=settings.sampling_overlap,
        chunking_mode=chunking_mode,
    ).args
    sampled = [sample_window(model, window, settings.seed) for window in windows]
    merged: Latent = SeedVR2TemporalMerge.execute(
        latents=sampled, temporal_overlap=[overlap]
    ).args[0]
    return merged


def sample_window(model: ModelPatcher, window: Latent, seed: int) -> Latent:
    throw_exception_if_processing_interrupted()
    positive, negative = SeedVR2Conditioning.execute(
        model=model, vae_conditioning=window
    ).args
    # 公式テンプレートのKSamplerと同じく、1ステップ、cfg 1、euler、simple。
    sampled: Latent = nodes.common_ksampler(
        model, seed, 1, 1.0, "euler", "simple", positive, negative, window
    )[0]
    return sampled


def decode_latent(vae: VAE, latent: Latent) -> torch.Tensor:
    """latentをVAEでデコードして`(フレーム数, 高さ, 幅, 3)`にする。"""
    decoded: torch.Tensor = vae.decode(latent["samples"])
    return decoded.reshape(-1, *decoded.shape[-3:])


def postprocess(
    decoded: torch.Tensor, resized: torch.Tensor, settings: UpscaleSettings
) -> tuple[NDArray[np.float32], ...]:
    """デコードした結果を本体の後処理へ通して、フレームごとの配列にする。

    後処理はチャンク全体の複製を何枚も作るので、
    4Kでまとめて渡すとそれだけでRAMを数十GB使う。
    4-Dの入力では色補正も切り落としもフレームごとに独立しているので、
    数フレームずつ渡して結果を並べても同じ出力になる。
    """
    frame_count = resized.shape[0]
    return tuple(
        frame
        for start in range(0, frame_count, POSTPROCESS_BATCH_FRAMES)
        for frame in postprocess_batch(
            decoded[start : start + POSTPROCESS_BATCH_FRAMES],
            resized[start : start + POSTPROCESS_BATCH_FRAMES],
            settings,
        )
    )


def postprocess_batch(
    decoded: torch.Tensor, resized: torch.Tensor, settings: UpscaleSettings
) -> tuple[NDArray[np.float32], ...]:
    part: torch.Tensor = SeedVR2PostProcessing.execute(
        images=decoded,
        original_resized_images=resized,
        color_correction_method=settings.color_correction,
    ).args[0]
    expected_shape = (resized.shape[0], settings.height, settings.width, 3)
    if tuple(part.shape) != expected_shape:
        raise RuntimeError(
            f"SeedVR2 returned shape {tuple(part.shape)}, expected {expected_shape}"
        )
    images: NDArray[np.float32] = part.float().cpu().numpy()
    # フレームごとに複製して、まとまり全体の配列への参照を残さない。
    # 参照のままだと、次のチャンクへ持ち越す数フレームがまとまりごとRAMに残る。
    return tuple(image.copy() for image in images)


def upscale_chunk(
    model: ModelPatcher, vae: VAE, chunk: Chunk, settings: UpscaleSettings
) -> Chunk:
    """1つのチャンクを公式の動画テンプレートと同じ順に本体のノードへ通す。

    リサイズ、前処理、VAEエンコード、latentの時間方向の分割、
    条件付け、1ステップのサンプリング、分割したlatentの合成、
    VAEデコード、後処理の順に進む。

    本体のノードはV3の`io.ComfyNode`なので、
    クラスメソッドの`execute`を直接呼んで`NodeOutput.args`から結果を取る。
    途中の大きなテンソルは、それぞれの段の関数を抜けた時点で手放される。
    """
    resized = resize([frame.rgb for frame in chunk], settings.width, settings.height)
    decoded = decode_latent(
        vae, sample_latent(model, encode_latent(vae, resized), settings)
    )
    images = postprocess(decoded, resized, settings)
    return tuple(
        Frame(image, frame.pts) for image, frame in zip(images, chunk, strict=True)
    )


def validate_frame_counts(chunk_frames: int, sampling_frames: int) -> None:
    """本体のSeedVR2は4n+1フレームを単位に扱うので、そうでない指定を拒否する。"""
    if (chunk_frames - 1) % 4 != 0:
        raise ValueError(f"chunk_frames must be 4n+1, got {chunk_frames}")
    if sampling_frames != 0 and (sampling_frames - 1) % 4 != 0:
        raise ValueError(f"sampling_frames must be 0 or 4n+1, got {sampling_frames}")


def stream_source_path(video: Input.Video) -> str:
    """動画の元のファイルのパスを返す。メモリ上にしか無い動画は扱えない。"""
    source = video.get_stream_source()
    if not isinstance(source, str):
        raise TypeError("SeedVR2 streaming requires a video backed by a file")
    return source


class GetVideoSize(ComfyNodeABC):
    @classmethod
    def INPUT_TYPES(cls) -> InputTypeDict:
        return {"required": {"video": (IO.VIDEO, {})}}

    RETURN_TYPES = (IO.INT, IO.INT)
    RETURN_NAMES = ("width", "height")
    FUNCTION = "get_size"
    CATEGORY = "video"

    @staticmethod
    def get_size(video: Input.Video) -> tuple[int, int]:
        return video.get_dimensions()


class SeedVR2StreamingVideoUpscaler(ComfyNodeABC):
    @classmethod
    def INPUT_TYPES(cls) -> InputTypeDict:
        return {
            "required": {
                "video": (IO.VIDEO, {}),
                "model": (IO.MODEL, {}),
                "vae": (IO.VAE, {}),
                "seed": (IO.INT, {"default": 42, "min": 0, "max": 2**64 - 1}),
                "output_width": (
                    IO.INT,
                    {"default": 3840, "min": 16, "max": 16384, "step": 2},
                ),
                "output_height": (
                    IO.INT,
                    {"default": 2160, "min": 16, "max": 16384, "step": 2},
                ),
                "color_correction": (
                    IO.COMBO,
                    {"options": ["lab", "wavelet", "adain", "none"], "default": "lab"},
                ),
                # 一度にRAMへ読むフレーム数。
                "chunk_frames": (
                    IO.INT,
                    {"default": 49, "min": 5, "max": 16384, "step": 4},
                ),
                # チャンクの境界で重ねて読み、混ぜるフレーム数。
                "chunk_overlap": (IO.INT, {"default": 4, "min": 0, "max": 64}),
                "sampling_frames": (IO.INT, {"default": 0, "min": 0, "max": 16384}),
                "sampling_overlap": (IO.INT, {"default": 1, "min": 0, "max": 16}),
                "filename_prefix": (IO.STRING, {"default": "seedvr2"}),
                # SVT-AV1 4.1.0はプリセット11以上のロスレスで、
                # デコードできないストリームを出力する。
                "preset": (IO.INT, {"default": 4, "min": 0, "max": 10}),
            }
        }

    # 出力は自身がファイルへ書き出す。
    RETURN_TYPES = ()
    FUNCTION = "upscale"
    CATEGORY = "video"
    OUTPUT_NODE = True

    @staticmethod
    def upscale(
        video: Input.Video,
        model: ModelPatcher,
        vae: VAE,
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
    ) -> VideoResult:
        source_path = stream_source_path(video)
        require_even_dimensions(output_width, output_height)
        validate_frame_counts(chunk_frames, sampling_frames)
        settings = UpscaleSettings(
            width=output_width,
            height=output_height,
            seed=seed,
            color_correction=color_correction,
            sampling_frames=sampling_frames,
            sampling_overlap=sampling_overlap,
        )
        source = probe(source_path)
        chunks = read_chunks(source_path, chunk_frames, chunk_overlap)

        def process(chunk: Chunk) -> Chunk:
            throw_exception_if_processing_interrupted()
            upscaled = upscale_chunk(model, vae, chunk, settings)
            logger.info(
                "SeedVR2 streaming upscale processed up to %.2f seconds",
                float(chunk[-1].pts * source.time_base),
            )
            return upscaled

        output = reserve_video_output(filename_prefix, output_width, output_height)
        with (
            writing(output) as partial_path,
            # 元動画の音声が出力へ入れられない形式なら、
            # 重い推論を始める前に書き出しの準備で失敗させる。
            lossless_av1_writer(
                str(partial_path),
                source_path,
                source,
                output_width,
                output_height,
                preset,
            ) as write,
        ):
            write_processed(write, chunks, process, chunk_overlap)
        return video_result(output)


NODE_CLASS_MAPPINGS: Final = {
    "GetVideoSize": GetVideoSize,
    "SeedVR2StreamingVideoUpscaler": SeedVR2StreamingVideoUpscaler,
}
NODE_DISPLAY_NAME_MAPPINGS: Final = {
    "GetVideoSize": "Get Video Size",
    "SeedVR2StreamingVideoUpscaler": "SeedVR2 Streaming Video Upscaler",
}
