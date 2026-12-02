"""長尺動画をチャンク単位で読み書きするモジュールの単体テスト。

アップスケールの本体はGPUが要るので、
ここでは処理を恒等写像に置き換えて、
読み込み、重なりの混ぜ方、書き出しの組み合わせを確かめる。

間違えても例外にならず、
フレームの重複や欠落、音ずれとして出力に紛れ込むので、
フレームの数と時刻と音声のパケットを元動画と突き合わせる。
"""

# PyAVの`add_stream`や`encode`や`mux`のスタブに型が付いておらず、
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
from av.video.reformatter import ColorRange, Colorspace
from core import chunked_video
from core.chunked_video import Chunk, ChunkStitcher, LosslessAv1Writer
from numpy.typing import NDArray

frame_rate = 24
audio_rate = 48000


def source_frames(count: int, width: int = 64, height: int = 48) -> NDArray[np.uint8]:
    """フレームごとに明るさの違う、なめらかなグラデーション。

    4:2:0の色差の間引きで大きく崩れないように、
    隣り合う画素の色の差を小さくしておく。
    """
    y = np.linspace(0, 1, height, dtype=np.float32).reshape(-1, 1)
    x = np.linspace(0, 1, width, dtype=np.float32).reshape(1, -1)
    frames: list[NDArray[np.uint8]] = []
    for index in range(count):
        level = index / max(1, count - 1)
        rgb = np.stack(
            [
                np.broadcast_to(x, (height, width)),
                np.broadcast_to(y, (height, width)),
                np.full((height, width), level, dtype=np.float32),
            ],
            axis=-1,
        )
        frames.append((rgb * 200 + 20).astype(np.uint8))
    return np.stack(frames)


def make_source(
    path: Path,
    count: int,
    with_audio: bool = True,
    pix_fmt: str = "yuv420p10le",
    audio_codec: str = "flac",
    audio_amplitude: int = 8000,
) -> NDArray[np.uint8]:
    """ffv1の映像と、既定ではflacの音声を持つMatroskaを作る。

    どちらもロスレスなので、
    元動画として読み直した時に書いた内容がそのまま返る。

    既定の`yuv420p10le`は10-bitのアニメの動画によくある形式で、
    swscaleが`rgb48le`へ正しく変換できない形式でもある。

    音声は440Hzのサイン波で、
    `audio_amplitude`を0にすると音声トラックはあるが無音の動画になる。
    """
    frames = source_frames(count)
    with av.open(str(path), mode="w", format="matroska") as container:
        video = container.add_stream("ffv1", rate=frame_rate)
        if not isinstance(video, av.VideoStream):
            raise TypeError(type(video))
        video.width = frames.shape[2]
        video.height = frames.shape[1]
        video.pix_fmt = pix_fmt
        audio = None
        if with_audio:
            audio = container.add_stream(audio_codec, rate=audio_rate, layout="stereo")
            if not isinstance(audio, av.AudioStream):
                raise TypeError(type(audio))
        for index, rgb in enumerate(frames):
            frame = av.VideoFrame.from_ndarray(rgb, format="rgb24")
            frame.pts = index
            frame.time_base = Fraction(1, frame_rate)
            container.mux(video.encode(frame))
        container.mux(video.encode(None))
        if audio is not None:
            samples = audio_rate * count // frame_rate
            tone = np.sin(np.arange(samples) / audio_rate * 2 * np.pi * 440)
            pcm = (tone * audio_amplitude).astype(np.int16)
            interleaved = np.stack([pcm, pcm], axis=-1).reshape(1, -1)
            frame = av.AudioFrame.from_ndarray(
                interleaved, format="s16", layout="stereo"
            )
            frame.sample_rate = audio_rate
            frame.pts = 0
            frame.time_base = Fraction(1, audio_rate)
            container.mux(audio.encode(frame))
            container.mux(audio.encode(None))
    return frames


def has_libsvtav1() -> bool:
    return has_encoder("libsvtav1")


def test_read_chunks_overlaps_previous_tail(tmp_path: Path) -> None:
    source = tmp_path / "source.mkv"
    make_source(source, 12, with_audio=False)
    chunks = list(chunked_video.read_chunks(str(source), 5, 2))
    assert [len(chunk.pts) for chunk in chunks] == [5, 5, 5, 3]
    for previous, current in zip(chunks, chunks[1:], strict=False):
        assert current.pts[:2] == previous.pts[-2:]
    all_pts = sorted({pts for chunk in chunks for pts in chunk.pts})
    assert len(all_pts) == 12


def test_read_chunks_does_not_repeat_carried_overlap(tmp_path: Path) -> None:
    # 11フレームは5フレームずつ2フレーム重ねると、ちょうど3つで読み終わる。
    # 持ち越した重なりだけでもう1つチャンクを作ると、同じフレームを2回処理する。
    source = tmp_path / "source.mkv"
    make_source(source, 11, with_audio=False)
    chunks = list(chunked_video.read_chunks(str(source), 5, 2))
    assert [len(chunk.pts) for chunk in chunks] == [5, 5, 5]


def test_read_chunks_rejects_chunk_too_short_for_overlap(tmp_path: Path) -> None:
    source = tmp_path / "source.mkv"
    make_source(source, 4, with_audio=False)
    with pytest.raises(ValueError):
        list(chunked_video.read_chunks(str(source), 4, 2))


def split_like_reader(
    frames: NDArray[np.float32], chunk_frames: int, overlap: int
) -> list[Chunk]:
    chunks: list[Chunk] = []
    start = 0
    while True:
        end = min(start + chunk_frames, len(frames))
        chunks.append(Chunk(frames[start:end], list(range(start, end))))
        if end == len(frames):
            return chunks
        start = end - overlap


@pytest.mark.parametrize(
    ("count", "chunk_frames", "overlap"),
    [(12, 5, 2), (11, 5, 2), (3, 5, 2), (20, 9, 0), (9, 9, 4)],
)
def test_stitcher_emits_every_frame_once_in_order(
    count: int, chunk_frames: int, overlap: int
) -> None:
    frames = np.arange(count, dtype=np.float32).reshape(-1, 1, 1, 1) * np.ones(
        (1, 2, 2, 3), dtype=np.float32
    )
    stitcher = ChunkStitcher(overlap)
    outputs = [
        stitcher.push(chunk)
        for chunk in split_like_reader(frames, chunk_frames, overlap)
    ]
    tail = stitcher.finish()
    if tail is not None:
        outputs.append(tail)
    assert [pts for chunk in outputs for pts in chunk.pts] == list(range(count))
    # 恒等写像なら、重なりを混ぜても元のフレームのままになる。
    np.testing.assert_allclose(
        np.concatenate([chunk.frames for chunk in outputs]), frames
    )


def test_stitcher_fades_from_previous_chunk_to_next() -> None:
    stitcher = ChunkStitcher(3)
    first = stitcher.push(
        Chunk(np.zeros((7, 1, 1, 3), dtype=np.float32), list(range(7)))
    )
    second = stitcher.push(
        Chunk(np.ones((7, 1, 1, 3), dtype=np.float32), list(range(4, 11)))
    )
    assert first.pts == [0, 1, 2, 3]
    assert second.pts[:3] == [4, 5, 6]
    faded = second.frames[:3, 0, 0, 0]
    # 前のチャンク(0)から次のチャンク(1)へ単調に移り、端の値そのものにはならない。
    assert 0 < faded[0] < faded[1] < faded[2] < 1


def test_stitcher_rejects_chunk_not_starting_at_tail() -> None:
    stitcher = ChunkStitcher(2)
    stitcher.push(Chunk(np.zeros((5, 1, 1, 3), dtype=np.float32), list(range(5))))
    with pytest.raises(ValueError):
        stitcher.push(
            Chunk(np.zeros((5, 1, 1, 3), dtype=np.float32), list(range(4, 9)))
        )


def write_identity(source: Path, output: Path, chunk_frames: int, overlap: int) -> None:
    info = chunked_video.probe(str(source))
    stitcher = ChunkStitcher(overlap)
    with av.open(str(source)) as container:
        stream = container.streams.video[0]
        width, height = stream.width, stream.height
    with LosslessAv1Writer(
        str(output),
        str(source),
        info,
        width,
        height,
        # ノードが受け付ける中で最も速いプリセット。
        # SVT-AV1 4.1.0は11以上のロスレスで読めないストリームを出す。
        preset=10,
    ) as writer:
        for chunk in chunked_video.read_chunks(str(source), chunk_frames, overlap):
            writer.write(stitcher.push(chunk))
        tail = stitcher.finish()
        if tail is not None:
            writer.write(tail)


def decoded_video(path: Path) -> tuple[list[float], NDArray[np.float32]]:
    with av.open(str(path)) as container:
        stream = container.streams.video[0]
        time_base = stream.time_base
        assert time_base is not None
        times: list[float] = []
        frames: list[NDArray[np.float32]] = []
        for frame in container.decode(stream):
            assert frame.pts is not None
            times.append(float(frame.pts * time_base))
            frames.append(chunked_video.to_rgb(frame))
    return times, np.stack(frames)


def audio_packets(path: Path) -> list[tuple[float, bytes]]:
    with av.open(str(path)) as container:
        streams = container.streams.audio
        return [
            (float(packet.pts * packet.time_base), bytes(packet))
            for packet in container.demux(*streams)
            if packet.pts is not None and packet.size > 0
        ]


def audio_span(path: Path) -> tuple[float, float]:
    """デコードした音声の始まりと終わりの時刻。"""
    with av.open(str(path)) as container:
        stream = container.streams.audio[0]
        start: float | None = None
        end = 0.0
        for frame in container.decode(stream):
            assert frame.pts is not None
            assert frame.time_base is not None
            time = float(frame.pts * frame.time_base)
            start = time if start is None else start
            end = time + frame.samples / frame.sample_rate
    assert start is not None
    return start, end


def has_encoder(name: str) -> bool:
    try:
        av.Codec(name, "w")
    except UnknownCodecError:
        return False
    return True


def test_to_rgb_reads_colors_of_subsampled_10bit_video(tmp_path: Path) -> None:
    # swscaleが`rgb48le`への変換で色を崩す形式でも、書いた色のまま読めること。
    source = tmp_path / "source.mkv"
    expected = source_frames(3).astype(np.float32) / 255
    make_source(source, 3, with_audio=False, pix_fmt="yuv420p10le")
    chunk = next(chunked_video.read_chunks(str(source), 3, 0))
    # 4:2:0の色差の間引きによる誤差だけが残る。
    assert float(np.abs(chunk.frames - expected).mean()) < 0.01


def test_to_rgb_reads_untagged_hd_video_as_bt709(tmp_path: Path) -> None:
    # 色空間のタグが無いHDの動画は、再生ソフトと同じくBT.709として読むこと。
    # BT.601として読むと、彩度の高い色ほど大きくずれる。
    source = tmp_path / "source.mkv"
    width, height = 16, 720
    expected = np.empty((height, width, 3), dtype=np.float32)
    expected[...] = (0.8, 0.2, 0.3)
    with av.open(str(source), mode="w", format="matroska") as container:
        video = container.add_stream("ffv1", rate=frame_rate)
        if not isinstance(video, av.VideoStream):
            raise TypeError(type(video))
        video.width = width
        video.height = height
        video.pix_fmt = "yuv444p10le"
        frame = av.VideoFrame.from_ndarray(expected, format="gbrpf32le").reformat(
            format="yuv444p10le",
            dst_colorspace=Colorspace.ITU709,
            dst_color_range=ColorRange.MPEG,
        )
        frame.pts = 0
        frame.time_base = Fraction(1, frame_rate)
        container.mux(video.encode(frame))
        container.mux(video.encode(None))
    with av.open(str(source)) as container:
        decoded = next(container.decode(container.streams.video[0]))
        # このテストが確かめたいのはタグが無い時の推定なので、
        # タグが付いたまま読めてしまっていないことを先に確かめる。
        assert decoded.colorspace == chunked_video.unspecified_colorspace
    chunk = next(chunked_video.read_chunks(str(source), 1, 0))
    np.testing.assert_allclose(chunk.frames[0], expected, atol=0.01)


@pytest.mark.skipif(not has_libsvtav1(), reason="FFmpeg is built without libsvtav1")
@pytest.mark.parametrize("pix_fmt", ["yuv420p10le", "yuv444p"])
def test_writer_keeps_frames_and_timestamps(tmp_path: Path, pix_fmt: str) -> None:
    source = tmp_path / "source.mkv"
    output = tmp_path / f"output{chunked_video.video_suffix}"
    make_source(source, 12, with_audio=False, pix_fmt=pix_fmt)
    write_identity(source, output, 5, 2)

    with av.open(str(output)) as container:
        assert "webm" in container.format.name
        video = container.streams.video[0]
        assert video.codec_context.codec.canonical_name == "av1"
        assert video.codec_context.pix_fmt == "yuv420p10le"

    source_times, source_rgb = decoded_video(source)
    output_times, output_rgb = decoded_video(output)
    assert output_times == pytest.approx(source_times, abs=1e-3)
    # 4:2:0へ間引く分だけ色差が崩れるが、なめらかな絵なら小さい。
    assert float(np.abs(output_rgb - source_rgb).mean()) < 0.01


@pytest.mark.skipif(
    not (has_libsvtav1() and has_encoder("libopus")),
    reason="FFmpeg is built without libsvtav1 or libopus",
)
def test_writer_encodes_other_audio_to_opus_in_sync(tmp_path: Path) -> None:
    # WebMに入れられないflacの音声は、同じ時間を占めるOpusへエンコードし直す。
    source = tmp_path / "source.mkv"
    output = tmp_path / f"output{chunked_video.video_suffix}"
    make_source(source, 12, audio_codec="flac")
    write_identity(source, output, 5, 2)

    with av.open(str(output)) as container:
        assert [
            stream.codec_context.codec.canonical_name
            for stream in container.streams.audio
        ] == ["opus"]
    source_start, source_end = audio_span(source)
    output_start, output_end = audio_span(output)
    # Opusのフレームは20msなので、終わりはその分まで後ろへ伸びうる。
    assert output_start == pytest.approx(source_start, abs=1e-3)
    assert source_end - 1e-3 <= output_end <= source_end + 0.02


@pytest.mark.skipif(
    not (has_libsvtav1() and has_encoder("libopus")),
    reason="FFmpeg is built without libsvtav1 or libopus",
)
def test_writer_copies_opus_audio_as_is(tmp_path: Path) -> None:
    # 元からOpusの音声はエンコードし直さずにパケットをそのまま入れる。
    source = tmp_path / "source.mkv"
    output = tmp_path / f"output{chunked_video.video_suffix}"
    make_source(source, 12, audio_codec="libopus")
    write_identity(source, output, 5, 2)
    assert audio_packets(output) == audio_packets(source)


@pytest.mark.skipif(not has_libsvtav1(), reason="FFmpeg is built without libsvtav1")
def test_writer_without_audio_adds_no_track(tmp_path: Path) -> None:
    # 音声の無い動画から、空の音声トラックなどを作らない。
    source = tmp_path / "source.mkv"
    output = tmp_path / f"output{chunked_video.video_suffix}"
    make_source(source, 7, with_audio=False)
    write_identity(source, output, 5, 1)
    with av.open(str(output)) as container:
        assert [stream.type for stream in container.streams] == ["video"]
    times, _ = decoded_video(output)
    assert len(times) == 7


def audio_peak(path: Path) -> float:
    """デコードした音声の振幅の最大値。満振幅を1とする。"""
    peak = 0.0
    with av.open(str(path)) as container:
        for frame in container.decode(container.streams.audio[0]):
            samples = frame.to_ndarray()
            scale = 32768 if samples.dtype.kind == "i" else 1
            peak = max(peak, float(np.abs(samples).max()) / scale)
    return peak


@pytest.mark.skipif(
    not (has_libsvtav1() and has_encoder("libopus")),
    reason="FFmpeg is built without libsvtav1 or libopus",
)
@pytest.mark.parametrize(
    "audio_codec",
    [
        # エンコードし直す経路。
        "flac",
        # そのままコピーする経路。
        "libopus",
    ],
)
def test_writer_keeps_silent_audio_silent(tmp_path: Path, audio_codec: str) -> None:
    # 音声トラックはあるが無音の動画で、
    # エンコードし直しや先頭と末尾の処理によるノイズを足さない。
    source = tmp_path / "source.mkv"
    output = tmp_path / f"output{chunked_video.video_suffix}"
    make_source(source, 12, audio_codec=audio_codec, audio_amplitude=0)
    write_identity(source, output, 5, 2)
    with av.open(str(output)) as container:
        assert [stream.type for stream in container.streams] == ["video", "audio"]
    assert audio_peak(source) == 0
    # -100dBFSより小さければ聞こえるノイズは無い。
    assert audio_peak(output) < 1e-5
