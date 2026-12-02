# IMAGEの並びを、SVT-AV1の10-bitロスレスのWebMとして保存するノード。
#
# AUDIOが繋がっていれば、Opusにして一緒に入れる。
# 音声は他のノードから何の形で来るか分からないので、
# 音声の準備とストリームの追加と書き込みに失敗しても、音声だけを諦めて映像は保存する。
# 諦めたことはログに残し、ComfyUIの画面にもトーストで知らせる。
#
# Opusのエンコーダを開けない失敗だけは、この対象にできない。
# PyAVは最初のパケットを書く時に全てのストリームのエンコーダをまとめて開くので、
# 映像を書き始める所で保存の全体が失敗する。
# エンコーダの設定は固定で、入力で変わるのはチャンネルの配置だけである。
# `CHANNEL_LAYOUTS`にある配置は、どれも開けることを確かめてある。
#
# PyAVの`add_stream`のスタブと、
# ComfyUI本体の`server.PromptServer`の`send_sync`に型が付いておらず、
# 呼ぶだけでstrictのUnknown系が出る。
# 上流に型が付くまではこのファイルでだけ落とす。
# pyright: reportUnknownArgumentType=none
# pyright: reportUnknownMemberType=none
# pyright: reportUnknownVariableType=none

import json
import logging
import math
from collections.abc import Mapping, Sequence
from dataclasses import dataclass
from fractions import Fraction
from itertools import accumulate
from types import MappingProxyType
from typing import Final

import av
import numpy as np
import torch
from av.container import OutputContainer
from av.error import FFmpegError
from comfy.comfy_types import IO, ComfyNodeABC, InputTypeDict
from comfy_api.latest import Input
from numpy.typing import NDArray
from server import PromptServer

from .core.lossless_av1 import (
    add_video_stream,
    require_even_dimensions,
    to_video_frame,
)
from .video_output import VideoResult, reserve_video_output, video_result, writing

logger = logging.getLogger(__name__)

# Opusのサンプリング周波数。
OPUS_SAMPLE_RATE: Final = 48000

# チャンネル数から、FFmpegのチャンネル配置の名前を引く表。
CHANNEL_LAYOUTS: Final[Mapping[int, str]] = MappingProxyType(
    {
        1: "mono",
        2: "stereo",
        3: "3.0",
        4: "quad",
        5: "5.0",
        6: "5.1",
        7: "6.1",
        8: "7.1",
    }
)


@dataclass(frozen=True)
class OpusSource:
    """Opusへエンコードする前の、48kHzへ変換し終えた音声。"""

    layout: str
    frames: Sequence[av.AudioFrame]


def notify_video_only(reason: object) -> None:
    """音声を諦めて映像だけを保存することを、ComfyUIの画面へ知らせる。

    ログは呼び出し側で残す。
    例外で音声を諦めた時はtracebackも残したいので、
    `exc_info`付きのログをその`except`の中に置く。
    """
    try:
        # 受け取る側は`web/notification.js`にある。
        PromptServer.instance.send_sync(
            "save-svt-av1.warning",
            {
                "summary": "音声を保存できませんでした",
                "detail": f"音声を保存できなかったため、映像のみ保存します: {reason}",
                "life": 24 * 60 * 60 * 1000,
            },
            PromptServer.instance.client_id,
        )
    # 通知は画面に出す補助でしかないので、何で失敗しても保存は続ける。
    except Exception:
        logger.warning("Failed to show audio warning in ComfyUI", exc_info=True)


def resample(
    waveform: torch.Tensor, sample_rate: int, layout: str
) -> list[av.AudioFrame]:
    """`(チャンネル数, サンプル数)`の波形を、48kHzのplanarなfloatのフレームにする。"""
    interleaved: NDArray[np.float32] = (
        waveform.transpose(0, 1).contiguous().view(1, -1).cpu().numpy()
    )
    source = av.AudioFrame.from_ndarray(interleaved, format="flt", layout=layout)
    source.sample_rate = sample_rate
    resampler = av.AudioResampler(format="fltp", layout=layout, rate=OPUS_SAMPLE_RATE)
    return [*resampler.resample(source), *resampler.resample(None)]


def to_mono(waveform: torch.Tensor) -> torch.Tensor:
    return waveform.mean(dim=0, keepdim=True)


def resample_keeping_channels(waveform: torch.Tensor, sample_rate: int) -> OpusSource:
    """チャンネルの構成をなるべく保ったまま変換する。保てなければmonoへ混ぜる。"""
    layout = CHANNEL_LAYOUTS.get(waveform.shape[0])
    if layout is None:
        return OpusSource("mono", resample(to_mono(waveform), sample_rate, "mono"))
    # monoで試し直すのは、PyAVがそのレイアウトを扱えなかった時だけにする。
    # PyAVは引数の検査では`ValueError`を、
    # FFmpegの失敗では`FFmpegError`の系統を投げる。
    # それ以外はmonoにしても直らないので、
    # 呼び出し側に任せて映像だけを保存する。
    try:
        return OpusSource(layout, resample(waveform, sample_rate, layout))
    except (ValueError, FFmpegError) as error:
        logger.warning("Failed to preserve audio channels; retrying as mono: %s", error)
        return OpusSource("mono", resample(to_mono(waveform), sample_rate, "mono"))


def prepare_audio(
    audio: Input.Audio, frame_rate: Fraction, frame_count: int
) -> OpusSource | None:
    """AUDIOを映像の長さに切り詰めて、Opusへエンコードできる形にする。

    入れる音声が無ければNoneを返す。
    """
    sample_rate = int(audio["sample_rate"])
    # 映像より長い音声は、映像の終わりで切る。
    sample_limit = math.ceil(sample_rate / frame_rate * frame_count)
    waveform = audio["waveform"][0][:, :sample_limit].float()
    if waveform.shape[0] == 0:
        logger.warning("Audio has no channels; saving video only")
        notify_video_only("音声のチャンネル数が0です")
        return None
    source = resample_keeping_channels(waveform, sample_rate)
    return source if source.frames else None


def prepare_audio_or_give_up(
    audio: Input.Audio | None, frame_rate: Fraction, frame_count: int
) -> OpusSource | None:
    if audio is None:
        return None
    try:
        return prepare_audio(audio, frame_rate, frame_count)
    # 音声は他のノードから何の形で来るか分からないので、
    # 何で失敗しても音声だけを諦めて映像は保存する。
    except Exception as error:
        logger.warning("Failed to prepare audio; saving video only", exc_info=True)
        notify_video_only(error)
        return None


def add_audio_stream(container: OutputContainer, layout: str) -> av.AudioStream | None:
    """`container`へOpusの音声ストリームを足す。足せなければNoneを返す。

    ここで分かるのは、libopusが無い、配置の名前が不正といった、足す時の失敗だけである。
    `add_stream`はエンコーダを開かないので、開けるかどうかはここでは分からない。
    """
    try:
        return container.add_stream("libopus", rate=OPUS_SAMPLE_RATE, layout=layout)
    # 映像はまだ書き始めていないので、音声を諦めれば映像は保存できる。
    # 失敗したストリームがコンテナに残ることがあるが、空の音声トラックになるだけである。
    #
    # 開けるかをここで`codec_context.open()`を呼んで確かめても、映像は守れない。
    # 開けなかったストリームはコンテナから取り除けず、
    # 映像を書き始める時にPyAVがもう一度開こうとして失敗する。
    except Exception as error:
        logger.warning("Failed to add audio stream; saving video only", exc_info=True)
        notify_video_only(error)
        return None


def mux_audio(
    container: OutputContainer, stream: av.AudioStream, source: OpusSource
) -> None:
    """変換し終えた音声を、先頭を時刻0としてエンコードして入れる。"""
    # 各フレームの時刻は、それより前のフレームのサンプル数の合計になる。
    starts = accumulate((frame.samples for frame in source.frames), initial=0)
    for frame, start in zip(source.frames, starts, strict=False):
        frame.pts = start
        frame.time_base = Fraction(1, frame.sample_rate)
        container.mux(stream.encode(frame))
    container.mux(stream.encode(None))


def write_video(
    path: str,
    images: torch.Tensor,
    frame_rate: Fraction,
    preset: int,
    audio: OpusSource | None,
    metadata: Mapping[str, str],
) -> None:
    """`(フレーム数, 高さ, 幅, チャンネル)`のIMAGEを動画として`path`へ書く。"""
    height, width = int(images.shape[1]), int(images.shape[2])
    time_base = 1 / frame_rate
    with av.open(path, mode="w", format="webm") as container:
        container.metadata.update(metadata)
        video_stream = add_video_stream(
            container, frame_rate, time_base, width, height, preset
        )
        # ストリームは映像を書き始める前に全て足しておく必要がある。
        audio_stream = (
            None if audio is None else add_audio_stream(container, audio.layout)
        )
        for index, image in enumerate(images):
            # IMAGEは4チャンネルのこともあるのでアルファは落とす。
            rgb: NDArray[np.float32] = image[..., :3].float().cpu().numpy()
            container.mux(video_stream.encode(to_video_frame(rgb, index, time_base)))
        container.mux(video_stream.encode(None))
        if audio is not None and audio_stream is not None:
            try:
                mux_audio(container, audio_stream, audio)
            # 映像は書き終えているので、音声の失敗で映像まで失わない。
            except Exception as error:
                logger.warning(
                    "Failed to write audio; saving video only", exc_info=True
                )
                notify_video_only(error)


def workflow_metadata(
    prompt: Mapping[str, object] | None, extra_pnginfo: Mapping[str, object] | None
) -> dict[str, str]:
    """本体のSaveImageがPNGへ書くのと同じ内容を、コンテナのメタデータの形にする。

    動画をComfyUIへ投げ込んでワークフローを復元できるようにする。
    """
    return {
        key: json.dumps(value)
        for key, value in (("prompt", prompt), ("extra_pnginfo", extra_pnginfo))
        if value is not None
    }


class SaveSvtAv1(ComfyNodeABC):
    @classmethod
    def INPUT_TYPES(cls) -> InputTypeDict:
        return {
            "required": {
                "images": (IO.IMAGE, {}),
                "filename_prefix": (IO.STRING, {"default": "ComfyUI"}),
                "fps": (IO.FLOAT, {"default": 24.0, "min": 0.01, "max": 1000.0}),
                # SVT-AV1 4.1.0はプリセット11以上のロスレスで、
                # デコードできないストリームを出力する。
                "preset": (IO.INT, {"default": 4, "min": 0, "max": 10}),
            },
            "optional": {"audio": (IO.AUDIO, {})},
            "hidden": {"prompt": "PROMPT", "extra_pnginfo": "EXTRA_PNGINFO"},
        }

    RETURN_TYPES = ()
    FUNCTION = "save"
    CATEGORY = "video"
    OUTPUT_NODE = True

    @staticmethod
    def save(
        images: torch.Tensor,
        filename_prefix: str,
        fps: float,
        preset: int,
        audio: Input.Audio | None = None,
        prompt: Mapping[str, object] | None = None,
        extra_pnginfo: Mapping[str, object] | None = None,
    ) -> VideoResult:
        height, width = int(images.shape[1]), int(images.shape[2])
        require_even_dimensions(width, height)
        frame_rate = Fraction(fps).limit_denominator(1001)
        output = reserve_video_output(filename_prefix, width, height)
        with writing(output) as partial_path:
            write_video(
                str(partial_path),
                images,
                frame_rate,
                preset,
                prepare_audio_or_give_up(audio, frame_rate, images.shape[0]),
                workflow_metadata(prompt, extra_pnginfo),
            )
        return video_result(output)


NODE_CLASS_MAPPINGS: Final = {"SaveSvtAv1": SaveSvtAv1}
NODE_DISPLAY_NAME_MAPPINGS: Final = {"SaveSvtAv1": "Save SVT-AV1 Lossless 10-bit WebM"}
