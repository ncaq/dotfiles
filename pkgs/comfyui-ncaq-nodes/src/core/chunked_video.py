# 長尺動画をチャンクに分けて読み、処理したフレームを逐次書き出す入出力。
#
# `seedvr2_streaming.py`がアップスケールに使う。
# 動画全体をRAMへ展開せずに済むよう、
# 読み込みも書き出しもチャンク単位で進める。
#
# 隣り合うチャンクは指定したフレーム数だけ重ねて読む。
# 重なったフレームは両方のチャンクで処理されるので、
# 書き出す前に重みを付けて混ぜ、チャンクの境界で絵が跳ねないようにする。
#
# フレームは1枚ずつ別の配列として持ち、チャンクはその並びにする。
# 1つの配列へ積み上げると、積み上げる時と重なりを混ぜる時に、
# チャンク全体と同じ大きさの複製が要る。
# 4Kでは49フレームのチャンク1つが約4.9GBになる。
#
# 出力はSVT-AV1の10-bitロスレスの映像と、元動画の音声を持つWebMにする。
# Matroskaより再生できる環境が広いからである。
# 映像の設定は`lossless_av1.py`にある。
#
# PyAVの`add_stream`や`demux`のスタブが共用体を返すので、
# 呼ぶだけでstrictのUnknown系が出る箇所がある。
# 上流に型が付くまではこのファイルでだけ落とす。
# pyright: reportUnknownMemberType=none
# pyright: reportUnknownVariableType=none
# pyright: reportUnknownArgumentType=none

# PyAVの`Packet`はスタブでは総称型だが、実行時には型引数を受け付けない。
# 注釈を評価しないようにして、スタブの型だけを使う。
from __future__ import annotations

import math
from collections.abc import Callable, Generator, Iterable, Iterator, Mapping
from contextlib import contextmanager
from dataclasses import dataclass
from fractions import Fraction
from functools import reduce
from itertools import islice
from typing import Final

import av
import numpy as np
from av.container import OutputContainer
from av.rational import AVRational
from av.stream import Stream
from av.video.reformatter import Colorspace
from numpy.typing import NDArray

from .lossless_av1 import (
    RGB_FORMAT,
    add_video_stream,
    require_even_dimensions,
    to_video_frame,
)

# WebMにそのまま入れられる音声のコーデック。
WEBM_AUDIO_CODECS: Final = frozenset({"opus", "vorbis"})

# Opusへエンコードし直す時の1チャンネルあたりのビットレート。
# ステレオで256kbpsになり、聞き分けられないとされる水準を十分に上回る。
# libopusの上限も1チャンネルあたり256kbpsなので、その範囲に収まる。
OPUS_BIT_RATE_PER_CHANNEL: Final = 128_000

# FFmpegの`AVColorSpace`で色空間が指定されていないことを表す値。
UNSPECIFIED_COLORSPACE: Final = 2


@dataclass(frozen=True)
class SourceInfo:
    """元動画の映像ストリームのうち、書き出しに引き継ぐ情報。"""

    time_base: Fraction
    frame_rate: Fraction


@dataclass(frozen=True)
class Frame:
    """1枚のフレーム。

    `rgb`は`(高さ, 幅, 3)`のRGBで、値は0から1の範囲にある。
    `pts`は元動画でのタイムスタンプで、単位は`SourceInfo.time_base`である。
    映像のフレームには元動画のタイムスタンプをそのまま付けて書き出す。
    音声も元のタイムスタンプを引き継ぐので、可変フレームレートの動画でも音ずれしない。
    """

    rgb: NDArray[np.float32]
    pts: int


# 連続したフレームのまとまり。
type Chunk = tuple[Frame, ...]


def to_fraction(value: AVRational) -> Fraction | None:
    """PyAVの有理数を`Fraction`にする。値が設定されていない時は`None`にする。

    PyAVは設定されていない時間基準やフレームレートを、
    `None`ではなく0や分母が0の`AVRational`で返す。どちらも偽になる。
    `AVRational`同士の演算は結果を32-bitへ丸めるので、
    こちらで計算に使う値は誤差の出ない`Fraction`にしておく。
    """
    return Fraction(value.numerator, value.denominator) if value else None


def probe(path: str) -> SourceInfo:
    with av.open(path) as container:
        stream = container.streams.video[0]
        time_base = to_fraction(stream.time_base)
        if time_base is None:
            raise ValueError(f"video stream has no time base: {path}")
        frame_rate = to_fraction(stream.average_rate) or to_fraction(
            stream.guessed_rate
        )
        if frame_rate is None:
            raise ValueError(f"video stream has no frame rate: {path}")
        return SourceInfo(time_base=time_base, frame_rate=frame_rate)


def to_rgb(frame: av.VideoFrame) -> NDArray[np.float32]:
    """デコードしたフレームを0から1のRGBにする。"""
    rgb = frame.reformat(
        format=RGB_FORMAT,
        # 色空間のタグがあればFFmpegがそれに従って変換する。
        # タグが無い時の既定はBT.601なので、
        # 再生ソフトと同じく、SDより大きい動画はBT.709とみなす。
        src_colorspace=(
            (Colorspace.ITU709 if frame.height > 576 else Colorspace.ITU601)
            if frame.colorspace == UNSPECIFIED_COLORSPACE
            else None
        ),
        src_color_range=frame.color_range,
    ).to_ndarray()
    return np.clip(rgb, 0, 1).astype(np.float32, copy=False)


def frame_pts(
    frame: av.VideoFrame,
    index: int,
    time_base: Fraction | None,
    frame_rate: Fraction | None,
) -> int:
    """フレームのタイムスタンプ。

    生のストリームのようにタイムスタンプを持たない動画では、
    フレームの順番と平均フレームレートから求める。
    """
    if frame.pts is not None:
        return frame.pts
    if time_base is None or frame_rate is None:
        raise ValueError("video frame has neither pts nor a frame rate to derive it")
    return round(index / frame_rate / time_base)


def overlapping_windows[T](
    items: Iterable[T], size: int, overlap: int
) -> Iterator[tuple[T, ...]]:
    """`items`を`size`個ずつ、`overlap`個だけ重ねて区切る。

    次のまとまりは前のまとまりの末尾`overlap`個から始まる。
    最後のまとまりだけは`size`より短くなりうる。

    `overlap`は0以上で`size`より小さくなければならない。
    そうでない引数は、読み始める前のこの呼び出しの時点で例外にする。
    """
    # 重なりがまとまりと同じ大きさだと、新しい要素を1つも読めずに先へ進めない。
    # 黙って最初のまとまりだけを返して残りを落とすことになるので拒否する。
    if not 0 <= overlap < size:
        raise ValueError(
            f"overlap must be >= 0 and less than size, got overlap={overlap} and size={size}"
        )

    def windows() -> Iterator[tuple[T, ...]]:
        iterator = iter(items)
        window = tuple(islice(iterator, size))
        while window:
            yield window
            fresh = tuple(islice(iterator, size - overlap))
            # 新しい要素が無ければ終える。
            # 重なりとして持ち越した要素だけのまとまりを作ると、同じ要素をもう一度渡すことになる。
            window = (*window[len(window) - overlap :], *fresh) if fresh else ()

    return windows()


def read_chunks(path: str, chunk_frames: int, overlap_frames: int) -> Iterator[Chunk]:
    """動画を`chunk_frames`ずつ、`overlap_frames`だけ重ねて読む。

    引数の誤りは、動画を開く前のこの呼び出しの時点で例外にする。
    """
    if overlap_frames < 0:
        raise ValueError(f"overlap_frames must be >= 0, got {overlap_frames}")
    # 重なりを混ぜる`stitch`のために、
    # 最後以外のチャンクは重なりを前後の両方に取れる長さを持たせる。
    if chunk_frames < overlap_frames * 2 + 1:
        raise ValueError(
            "chunk_frames must be at least twice overlap_frames plus one, "
            f"got chunk_frames={chunk_frames} and overlap_frames={overlap_frames}"
        )
    return overlapping_windows(decode_frames(path), chunk_frames, overlap_frames)


def decode_frames(path: str) -> Iterator[Frame]:
    """動画のフレームを先頭から1枚ずつ読む。"""
    with av.open(path) as container:
        stream = container.streams.video[0]
        stream.thread_type = "AUTO"
        time_base = to_fraction(stream.time_base)
        frame_rate = to_fraction(stream.average_rate) or to_fraction(
            stream.guessed_rate
        )
        for index, frame in enumerate(container.decode(stream)):
            yield Frame(to_rgb(frame), frame_pts(frame, index, time_base, frame_rate))


def crossfade_weights(overlap: int) -> NDArray[np.float32]:
    """重なりの各フレームで、前のチャンクに掛ける重み。

    次のチャンクには`1 - 重み`を掛ける。
    両端の0と1を除いた半周期のコサインで、
    前のチャンクから次のチャンクへ滑らかに移す。
    """
    position = np.arange(1, overlap + 1, dtype=np.float64) / (overlap + 1)
    return (0.5 + 0.5 * np.cos(np.pi * position)).astype(np.float32)


def stitch(tail: Chunk, chunk: Chunk, overlap_frames: int) -> tuple[Chunk, Chunk]:
    """重ねて処理したチャンクを、前のチャンクの末尾と混ぜてつなぐ。

    `tail`は前のチャンクから持ち越した末尾で、最初のチャンクでは空にする。
    戻り値は、書き出してよいフレームと、次のチャンクへ持ち越す末尾の組である。
    最後のチャンクの末尾は、呼び出し側がそのまま書き出す。
    """
    overlap = len(tail)
    head_pts = tuple(frame.pts for frame in chunk[:overlap])
    tail_pts = tuple(frame.pts for frame in tail)
    if head_pts != tail_pts:
        raise ValueError(
            "chunk does not start with the previous chunk's tail: "
            f"expected {tail_pts}, got {head_pts}"
        )
    blended = tuple(
        Frame(
            previous.rgb * weight + current.rgb * (np.float32(1) - weight), current.pts
        )
        for previous, current, weight in zip(
            tail, chunk, crossfade_weights(overlap), strict=False
        )
    )
    stitched = (*blended, *chunk[overlap:])
    # 重なりとして混ぜた先頭は既に確定しているので、
    # 次のチャンクと混ぜる末尾には含めない。
    keep = max(len(stitched) - overlap_frames, overlap)
    return stitched[:keep], stitched[keep:]


def write_processed(
    write: Callable[[Chunk], None],
    chunks: Iterable[Chunk],
    process: Callable[[Chunk], Chunk],
    overlap_frames: int,
) -> None:
    """重ねて読んだチャンクを1つずつ`process`へ通し、重なりを混ぜて`write`へ渡す。

    `process`は受け取ったチャンクと同じ時刻のフレームを同じ数だけ返すこと。
    """

    # 処理した結果を持つのはこの関数の中だけにして、
    # 次のチャンクを処理している間は持ち越す末尾しか残らないようにする。
    # 呼び出し側で処理済みのチャンクの列を作ってから渡す形にすると、
    # 次のチャンクの処理中にも前の結果がRAMに残る。
    def step(tail: Chunk, chunk: Chunk) -> Chunk:
        ready, next_tail = stitch(tail, process(chunk), overlap_frames)
        write(ready)
        return next_tail

    write(reduce(step, chunks, ()))


@dataclass(frozen=True)
class CopiedAudio:
    """パケットをそのままコピーする音声の出力先。"""

    stream: Stream


@dataclass(frozen=True)
class EncodedAudio:
    """デコードしてOpusへエンコードし直す音声の出力先。"""

    stream: av.AudioStream


type AudioRoute = CopiedAudio | EncodedAudio


def add_audio_route(output: OutputContainer, source: av.AudioStream) -> AudioRoute:
    """元動画の音声ストリームに対応する出力のストリームを作る。

    WebMに入れられる音声はOpusとVorbisだけなので、
    元の音声がそのどちらかならそのままコピーし、
    それ以外は十分に高いビットレートのOpusへエンコードし直す。
    """
    if source.codec_context.codec.canonical_name in WEBM_AUDIO_CODECS:
        return CopiedAudio(output.add_stream_from_template(source))
    layout = source.codec_context.layout
    stream = output.add_stream("libopus", rate=48000, layout=layout.name)
    stream.bit_rate = OPUS_BIT_RATE_PER_CHANNEL * len(layout.channels)
    return EncodedAudio(stream)


def mux_audio(
    output: OutputContainer, route: AudioRoute, packet: av.Packet[Stream]
) -> None:
    """元動画の音声のパケット1つを、出力へ入れる。"""
    match route:
        case CopiedAudio(stream):
            # demuxが最後に返す中身の無いパケットは、コピーする先へは入れない。
            if packet.dts is not None:
                packet.stream = stream
                output.mux(packet)
        case EncodedAudio(stream):
            # デコードしたフレームは元の時刻を持っているので、
            # エンコーダがOpusの48kHzと決まったフレーム長へ変換しても時刻は引き継がれる。
            # 中身の無いパケットは、デコーダに残ったフレームを出させる。
            for frame in packet.decode():
                if isinstance(frame, av.AudioFrame):
                    output.mux(stream.encode(frame))


def packet_seconds(packet: av.Packet[Stream]) -> float | None:
    """パケットの時刻を秒で返す。demuxが最後に返す中身の無いパケットは時刻を持たない。"""
    if packet.dts is None:
        return None
    time = packet.pts if packet.pts is not None else packet.dts
    return float(time * packet.time_base)


def audio_feeder(
    output: OutputContainer,
    routes: Mapping[int, AudioRoute],
    packets: Iterable[av.Packet[Stream]],
) -> Generator[None, float]:
    """`send`で受け取った秒数までの音声を、その都度出力へ入れるコルーチン。

    受け取った秒数より後のパケットは、次の`send`まで手元に持つ。
    音声を使い切った後も`send`を受け付ける。
    """
    limit = yield
    for packet in packets:
        seconds = packet_seconds(packet)
        while seconds is not None and seconds > limit:
            limit = yield
        mux_audio(output, routes[packet.stream.index], packet)
    while True:
        yield


@contextmanager
def lossless_av1_writer(
    path: str,
    source_path: str,
    source: SourceInfo,
    width: int,
    height: int,
    preset: int,
) -> Generator[Callable[[Chunk], None]]:
    """フレームをSVT-AV1の10-bitロスレスで逐次書き出す関数を貸し出す。

    元動画の音声ストリームも全て引き継ぐ。
    `with`を正常に抜けた時に、エンコーダに残った分を書き出して閉じる。
    例外で抜けた時は書きかけのまま閉じるので、ファイルの後始末は呼び出し側が行う。
    """
    require_even_dimensions(width, height)
    with (
        av.open(path, mode="w", format="webm") as output,
        av.open(source_path) as audio_input,
    ):
        video = add_video_stream(
            output, source.frame_rate, source.time_base, width, height, preset
        )
        audio_streams = tuple(audio_input.streams.audio)
        # 元の音声ストリームの番号から、出力先を引く。
        routes = {
            stream.index: add_audio_route(output, stream) for stream in audio_streams
        }
        # エンコーダを開いてヘッダを書くところまで済ませる。
        # 音声のチャンネル配置をOpusが扱えないような失敗を、
        # 重い推論を始める前に表に出すためである。
        output.start_encoding()
        feed_audio = audio_feeder(
            output,
            routes,
            audio_input.demux(*audio_streams) if audio_streams else (),
        )
        # 最初の`yield`まで進めて、`send`を受け取れる状態にする。
        next(feed_audio)

        def mux_video(packets: Iterable[av.Packet[av.VideoStream]]) -> None:
            for packet in packets:
                # 映像のパケットより前の時刻の音声を先に入れて、
                # 音声と映像を交互に並べる。
                # まとめて後から入れるとmuxerがその間の映像を全て抱え込む。
                if packet.pts is not None:
                    feed_audio.send(float(packet.pts * packet.time_base))
                output.mux(packet)

        def write(chunk: Chunk) -> None:
            for frame in chunk:
                mux_video(
                    video.encode(to_video_frame(frame.rgb, frame.pts, video.time_base))
                )

        yield write
        mux_video(video.encode(None))
        feed_audio.send(math.inf)
        for route in routes.values():
            if isinstance(route, EncodedAudio):
                output.mux(route.stream.encode(None))
