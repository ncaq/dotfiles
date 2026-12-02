# SVT-AV1の10-bitロスレスの映像を書き出すための、ストリームの設定とフレームの変換。
#
# 動画を保存するノードが共有する。
# SVT-AV1が受け付けるのは4:2:0だけなので、
# RGBからYUVへの変換と色差の間引きの後がロスレスになる。
# YUVはBT.709のlimited rangeにして、その旨をタグとして書く。
# タグを書かずに変換をエンコーダへ任せるとBT.601の係数で変換され、
# タグの無いHDの動画をBT.709とみなす再生ソフトで色がずれる。
#
# PyAVの`add_stream`のスタブが共用体を返すので、
# 呼ぶだけでstrictのUnknown系が出る箇所がある。
# 上流に型が付くまではこのファイルでだけ落とす。
# pyright: reportUnknownMemberType=none
# pyright: reportUnknownVariableType=none
from fractions import Fraction
from typing import Final

import av
import numpy as np
from av.container import OutputContainer
from av.video.reformatter import ColorPrimaries, ColorRange, Colorspace, ColorTrc
from numpy.typing import NDArray

# 拡張子にロスレスかどうかとコーデック名も含めて、
# メタデータを確認しなくてもファイル名だけで中身が分かるようにする。
VIDEO_SUFFIX: Final = ".lossless.av1.webm"

# 浮動小数点のRGBを受け渡す時のピクセル形式。
#
# ComfyUIの環境のswscaleは、
# `yuv420p10le`や`nv12`から`rgb48le`への変換で色差を取り違えて、
# 色が大きく崩れたフレームを返す。
# `gbrpf32le`ならどの形式からも正しく変換され、
# PyAVの`to_ndarray`と`from_ndarray`もRGBの順の配列を扱う。
# 16-bitへ丸めずに浮動小数点のままYUVと変換できる利点もある。
RGB_FORMAT: Final = "gbrpf32le"

YUV_FORMAT: Final = "yuv420p10le"


def require_even_dimensions(width: int, height: int) -> None:
    """4:2:0では幅も高さも偶数でなければならないので、奇数なら例外にする。"""
    if width % 2 != 0 or height % 2 != 0:
        raise ValueError(f"SVT-AV1 requires even dimensions, got {width}x{height}")


def add_video_stream(
    container: OutputContainer,
    frame_rate: Fraction,
    time_base: Fraction,
    width: int,
    height: int,
    preset: int,
) -> av.VideoStream:
    """`container`へSVT-AV1の10-bitロスレスの映像ストリームを足す。"""
    stream = container.add_stream("libsvtav1", rate=frame_rate, time_base=time_base)
    # PyAVの型スタブはコーデック名のLiteral一覧にlibsvtav1を持たないため、
    # 音声や字幕のストリームも含む共用体が返る扱いになる。
    if not isinstance(stream, av.VideoStream):
        raise TypeError(f"libsvtav1 stream is not a video stream: {type(stream)}")
    stream.width = width
    stream.height = height
    stream.pix_fmt = YUV_FORMAT
    stream.bit_rate = 0
    stream.codec_context.colorspace = Colorspace.ITU709.value
    stream.codec_context.color_range = ColorRange.MPEG.value
    stream.codec_context.color_primaries = ColorPrimaries.BT709.value
    stream.codec_context.color_trc = ColorTrc.BT709.value
    stream.options = {"preset": str(preset), "svtav1-params": "lossless=1"}
    return stream


def to_video_frame(
    rgb: NDArray[np.float32], pts: int, time_base: Fraction | None
) -> av.VideoFrame:
    """0から1の`(高さ, 幅, 3)`のRGBを、エンコーダへ渡すYUVのフレームにする。"""
    frame = av.VideoFrame.from_ndarray(
        np.ascontiguousarray(np.clip(rgb, 0, 1), dtype=np.float32),
        format=RGB_FORMAT,
    ).reformat(
        format=YUV_FORMAT,
        dst_colorspace=Colorspace.ITU709,
        dst_color_range=ColorRange.MPEG,
        dst_color_trc=ColorTrc.BT709,
        dst_color_primaries=ColorPrimaries.BT709,
    )
    frame.pts = pts
    frame.time_base = time_base
    return frame
