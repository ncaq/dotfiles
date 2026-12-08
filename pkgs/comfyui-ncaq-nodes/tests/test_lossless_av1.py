"""SVT-AV1のロスレスの映像ストリームの設定と、フレームの変換の単体テスト。

色の変換を間違えても例外にはならず、
再生した時の色がずれるだけなので、書いた色のまま読めることを確かめる。
"""

# PyAVの`encode`や`mux`のスタブに型が付いておらず、
# 呼ぶだけでstrictのUnknown系が出る。
# 上流に型が付くまではこのファイルでだけ落とす。
# pyright: reportUnknownArgumentType=none
# pyright: reportUnknownMemberType=none
# pyright: reportUnknownVariableType=none

from fractions import Fraction
from pathlib import Path

import av
import numpy as np
import pytest
from av.codec.codec import UnknownCodecError
from av.video.reformatter import ColorPrimaries, ColorRange, Colorspace, ColorTrc

from core import lossless_av1


def has_libsvtav1() -> bool:
    try:
        av.Codec("libsvtav1", "w")
    except UnknownCodecError:
        return False
    return True


@pytest.mark.parametrize(("width", "height"), [(63, 64), (64, 63)])
def test_rejects_odd_dimensions(width: int, height: int) -> None:
    with pytest.raises(ValueError, match="even dimensions"):
        lossless_av1.require_even_dimensions(width, height)


def test_accepts_even_dimensions() -> None:
    lossless_av1.require_even_dimensions(64, 48)


@pytest.mark.skipif(not has_libsvtav1(), reason="FFmpeg is built without libsvtav1")
def test_writes_hd_video_as_tagged_bt709(tmp_path: Path) -> None:
    # 変換をエンコーダへ任せるとBT.601の係数でタグ無しに書かれ、
    # タグの無いHDの動画をBT.709とみなす再生ソフトで彩度の高い色がずれる。
    path = tmp_path / f"output{lossless_av1.VIDEO_SUFFIX}"
    # SVT-AV1は幅が64未満の映像を受け付けない。
    width, height = 64, 720
    frame_rate = Fraction(24)
    expected = np.empty((height, width, 3), dtype=np.float32)
    expected[...] = (0.8, 0.2, 0.3)
    with av.open(str(path), mode="w", format="webm") as container:
        stream = lossless_av1.add_video_stream(
            container, frame_rate, 1 / frame_rate, width, height, preset=10
        )
        container.mux(
            stream.encode(lossless_av1.to_video_frame(expected, 0, 1 / frame_rate))
        )
        container.mux(stream.encode(None))
    with av.open(str(path)) as container:
        video = container.streams.video[0]
        assert video.codec_context.pix_fmt == lossless_av1.YUV_FORMAT
        decoded = next(container.decode(video))
        # タグを1つでも書き漏らすと、再生ソフトがその分だけ推定に頼ることになる。
        # FFmpegでは、変換行列と原色と伝達特性のBT.709も、limited rangeも1で表す。
        assert decoded.colorspace == 1
        assert decoded.color_range == ColorRange.MPEG.value
        assert decoded.color_primaries == ColorPrimaries.BT709.value
        assert decoded.color_trc == ColorTrc.BT709.value
        rgb = decoded.reformat(
            format=lossless_av1.RGB_FORMAT, src_colorspace=Colorspace.ITU709
        ).to_ndarray()
    np.testing.assert_allclose(rgb, expected, atol=0.01)
