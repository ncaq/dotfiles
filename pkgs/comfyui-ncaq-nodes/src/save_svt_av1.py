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
import os
from fractions import Fraction
from typing import TypedDict

import av
import folder_paths
import torch
from av.error import FFmpegError
from server import PromptServer

logger = logging.getLogger(__name__)


class AudioInput(TypedDict):
    """ComfyUIのAUDIO型。

    本体には型注釈が無いので、
    `comfy_extras`が組み立てているこの2つのキーをこちらで書き起こす。
    形が違えば下のtryが受けて音声を諦めるだけで、映像の保存は続く。
    """

    waveform: torch.Tensor
    sample_rate: int


# 拡張子にロスレスかどうかとコーデック名も含めて、
# メタデータを確認しなくてもファイル名だけで中身が分かるようにする。
# このノードは常に10-bit SVT-AV1 losslessのWebMを書き出す。
video_suffix = ".lossless.av1.webm"


def notify_video_only(reason: object) -> None:
    """音声を諦めて映像だけを保存することを、ComfyUIの画面へ知らせる。

    ログは呼び出し側で残す。
    例外で音声を諦めた時はtracebackも残したいので、
    `exc_info`付きのログをその`except`の中に置く。
    """
    try:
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


class SaveSvtAv1:
    @classmethod
    def INPUT_TYPES(cls) -> dict[str, object]:
        return {
            "required": {
                "images": ("IMAGE",),
                "filename_prefix": ("STRING", {"default": "ComfyUI"}),
                "fps": ("FLOAT", {"default": 24.0, "min": 0.01, "max": 1000.0}),
                "preset": ("INT", {"default": 4, "min": 0, "max": 10}),
            },
            "optional": {"audio": ("AUDIO",)},
            "hidden": {"prompt": "PROMPT", "extra_pnginfo": "EXTRA_PNGINFO"},
        }

    RETURN_TYPES = ()
    FUNCTION = "save"
    CATEGORY = "video"
    OUTPUT_NODE = True

    def save(
        self,
        images: torch.Tensor,
        filename_prefix: str,
        fps: float,
        preset: int,
        audio: AudioInput | None = None,
        prompt: dict[str, object] | None = None,
        extra_pnginfo: dict[str, object] | None = None,
    ) -> dict[str, object]:
        height, width = images.shape[1:3]
        if width % 2 != 0 or height % 2 != 0:
            raise ValueError(f"SVT-AV1 requires even dimensions, got {width}x{height}")

        output_dir, filename, counter, subfolder, _ = folder_paths.get_save_image_path(
            filename_prefix,
            folder_paths.get_output_directory(),
            width,
            height,
        )
        output_name = f"{filename}_{counter:05}_{video_suffix}"
        output_path = os.path.join(output_dir, output_name)
        partial_path = os.path.join(
            output_dir, f"{filename}_{counter:05}_.partial{video_suffix}"
        )
        frame_rate = Fraction(fps).limit_denominator(1001)

        with av.open(partial_path, mode="w") as container:
            if prompt is not None:
                container.metadata["prompt"] = json.dumps(prompt)
            if extra_pnginfo is not None:
                container.metadata["extra_pnginfo"] = json.dumps(extra_pnginfo)

            video_stream = container.add_stream("libsvtav1", rate=frame_rate)
            # PyAVの型スタブはコーデック名のLiteral一覧にlibsvtav1を持たないため、
            # 音声や字幕のストリームも含む共用体が返る扱いになる。
            # 実際には映像ストリームなので絞ってから属性を設定する。
            if not isinstance(video_stream, av.VideoStream):
                raise TypeError(
                    f"libsvtav1 stream is not a video stream: {type(video_stream)}"
                )
            video_stream.width = width
            video_stream.height = height
            video_stream.pix_fmt = "yuv420p10le"
            video_stream.bit_rate = 0
            video_stream.options = {
                "preset": str(preset),
                "svtav1-params": "lossless=1",
            }

            audio_stream = None
            audio_frames: list[av.AudioFrame] = []
            if audio is not None:
                try:
                    sample_rate = int(audio["sample_rate"])
                    waveform = audio["waveform"][0]
                    sample_limit = math.ceil(
                        (sample_rate / frame_rate) * images.shape[0]
                    )
                    waveform = waveform[:, :sample_limit].float()
                    layouts = {
                        1: "mono",
                        2: "stereo",
                        3: "3.0",
                        4: "quad",
                        5: "5.0",
                        6: "5.1",
                        7: "6.1",
                        8: "7.1",
                    }
                    if waveform.shape[0] != 0:
                        layout = layouts.get(waveform.shape[0], "mono")
                        if waveform.shape[0] not in layouts:
                            waveform = waveform.mean(dim=0, keepdim=True)

                        def convert_audio(
                            source: torch.Tensor, target_layout: str
                        ) -> list[av.AudioFrame]:
                            source_array = (
                                source.transpose(0, 1)
                                .contiguous()
                                .view(1, -1)
                                .cpu()
                                .numpy()
                            )
                            source_frame = av.AudioFrame.from_ndarray(
                                source_array, format="flt", layout=target_layout
                            )
                            source_frame.sample_rate = sample_rate
                            resampler = av.AudioResampler(
                                format="fltp", layout=target_layout, rate=48000
                            )
                            return resampler.resample(
                                source_frame
                            ) + resampler.resample(None)

                        # monoで試し直すのは、PyAVがそのレイアウトを扱えなかった時だけにする。
                        # PyAVは引数の検査では`ValueError`を、
                        # FFmpegの失敗では`FFmpegError`の系統を投げる。
                        # それ以外はmonoにしても直らないので、
                        # 外側のtryに任せて映像だけを保存する。
                        try:
                            audio_frames = convert_audio(waveform, layout)
                        except (ValueError, FFmpegError) as error:
                            logger.warning(
                                "Failed to preserve audio channels; retrying as mono: %s",
                                error,
                            )
                            layout = "mono"
                            audio_frames = convert_audio(
                                waveform.mean(dim=0, keepdim=True), layout
                            )

                        if audio_frames:
                            audio_stream = container.add_stream(
                                "libopus", rate=48000, layout=layout
                            )
                    else:
                        logger.warning("Audio has no channels; saving video only")
                        notify_video_only("音声のチャンネル数が0です")
                # 音声は他のノードから何の形で来るか分からないので、
                # 何で失敗しても音声だけを諦めて映像は保存する。
                except Exception as error:
                    logger.warning(
                        "Failed to prepare audio; saving video only", exc_info=True
                    )
                    notify_video_only(error)

            for image in images:
                rgb48 = (
                    image[..., :3]
                    .float()
                    .mul(65535)
                    .round()
                    .clamp(0, 65535)
                    .to(torch.uint16)
                    .contiguous()
                    .cpu()
                    .numpy()
                )
                frame = av.VideoFrame.from_ndarray(rgb48, format="rgb48le")
                for packet in video_stream.encode(frame):
                    container.mux(packet)
            container.mux(video_stream.encode())

            if audio_stream is not None:
                try:
                    audio_pts = 0
                    for frame in audio_frames:
                        frame.pts = audio_pts
                        frame.time_base = Fraction(1, frame.sample_rate)
                        audio_pts += frame.samples
                        container.mux(audio_stream.encode(frame))
                    container.mux(audio_stream.encode(None))
                # 映像は書き終えているので、音声の失敗で映像まで失わない。
                except Exception as error:
                    logger.warning(
                        "Failed to write audio; saving video only", exc_info=True
                    )
                    notify_video_only(error)

        os.replace(partial_path, output_path)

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


NODE_CLASS_MAPPINGS: dict[str, type[SaveSvtAv1]] = {"SaveSvtAv1": SaveSvtAv1}
NODE_DISPLAY_NAME_MAPPINGS: dict[str, str] = {
    "SaveSvtAv1": "Save SVT-AV1 Lossless 10-bit WebM"
}
