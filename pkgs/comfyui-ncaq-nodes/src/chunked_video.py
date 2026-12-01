# 長尺動画をチャンクに分けて読み、処理したフレームを逐次書き出す入出力。
#
# `seedvr2_streaming.py`がアップスケールに使う。
# 動画全体をRAMへ展開せずに済むよう、
# 読み込みも書き出しもチャンク単位で進める。
#
# ComfyUI本体やtorchに触れないので、
# `tests/test_chunked_video.py`が素のモジュールとして確かめる。
#
# 隣り合うチャンクは指定したフレーム数だけ重ねて読む。
# 重なったフレームは両方のチャンクで処理されるので、
# 書き出す前に重みを付けて混ぜ、チャンクの境界で絵が跳ねないようにする。
#
# 出力はSVT-AV1の10-bitロスレスの映像と、元動画の音声を持つWebMにする。
# Matroskaより再生できる環境が広いからである。
# WebMに入れられる音声はOpusとVorbisだけなので、
# 元の音声がそのどちらかならそのままコピーし、
# それ以外は十分に高いビットレートのOpusへエンコードし直す。
#
# 映像のフレームには元動画のタイムスタンプをそのまま付ける。
# 音声も元のタイムスタンプを引き継ぐので、
# 可変フレームレートの動画でも音ずれしない。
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
from collections.abc import Iterator, Sequence
from dataclasses import dataclass
from fractions import Fraction
from types import TracebackType
from typing import Self

import av
import numpy as np
from av.stream import Stream
from av.video.reformatter import ColorPrimaries, ColorRange, Colorspace, ColorTrc
from numpy.typing import NDArray

# 拡張子にロスレスかどうかとコーデック名も含めて、
# メタデータを確認しなくてもファイル名だけで中身が分かるようにする。
video_suffix = ".lossless.av1.webm"

# WebMにそのまま入れられる音声のコーデック。
webm_audio_codecs = frozenset({"opus", "vorbis"})

# Opusへエンコードし直す時の1チャンネルあたりのビットレート。
# ステレオで256kbpsになり、聞き分けられないとされる水準を十分に上回る。
# libopusの上限も1チャンネルあたり256kbpsなので、その範囲に収まる。
opus_bit_rate_per_channel = 128_000

# FFmpegの`AVColorSpace`で色空間が指定されていないことを表す値。
unspecified_colorspace = 2


@dataclass(frozen=True)
class SourceInfo:
    """元動画の映像ストリームのうち、書き出しに引き継ぐ情報。"""

    time_base: Fraction
    frame_rate: Fraction


@dataclass(frozen=True)
class Chunk:
    """連続したフレームのまとまり。

    `frames`は`(フレーム数, 高さ, 幅, 3)`のRGBで、値は0から1の範囲にある。
    `pts`は各フレームの元動画でのタイムスタンプで、
    単位は`SourceInfo.time_base`である。
    """

    frames: NDArray[np.float32]
    pts: list[int]


def probe(path: str) -> SourceInfo:
    with av.open(path) as container:
        stream = container.streams.video[0]
        if stream.time_base is None:
            raise ValueError(f"video stream has no time base: {path}")
        frame_rate = stream.average_rate or stream.guessed_rate
        if frame_rate is None:
            raise ValueError(f"video stream has no frame rate: {path}")
        return SourceInfo(time_base=stream.time_base, frame_rate=frame_rate)


def to_rgb(frame: av.VideoFrame) -> NDArray[np.float32]:
    """デコードしたフレームを0から1のRGBにする。

    色空間のタグがあればFFmpegがそれに従って変換する。
    タグが無い時の既定はBT.601なので、
    再生ソフトと同じく、SDより大きい動画はBT.709とみなす。

    RGBは`gbrpf32le`で受け取る。
    ComfyUIの環境のswscaleは、
    `yuv420p10le`や`nv12`から`rgb48le`への変換で色差を取り違えて、
    色が大きく崩れたフレームを返す。
    `gbrpf32le`ならどの形式からも正しく変換され、
    PyAVの`to_ndarray`もRGBの順の配列を返す。
    """
    src_colorspace = None
    if frame.colorspace == unspecified_colorspace:
        src_colorspace = Colorspace.ITU709 if frame.height > 576 else Colorspace.ITU601
    rgb = frame.reformat(
        format="gbrpf32le",
        src_colorspace=src_colorspace,
        src_color_range=frame.color_range,
    ).to_ndarray()
    return np.clip(rgb, 0, 1).astype(np.float32, copy=False)


def read_chunks(path: str, chunk_frames: int, overlap_frames: int) -> Iterator[Chunk]:
    """動画を`chunk_frames`ずつ、`overlap_frames`だけ重ねて読む。

    次のチャンクは前のチャンクの末尾`overlap_frames`枚から始まる。
    最後のチャンクだけは`chunk_frames`より短くなりうる。
    重なりを混ぜる`ChunkStitcher`のために、
    最後以外のチャンクは重なりを前後の両方に取れる長さを持たせる。
    """
    if overlap_frames < 0:
        raise ValueError(f"overlap_frames must be >= 0, got {overlap_frames}")
    if chunk_frames < overlap_frames * 2 + 1:
        raise ValueError(
            "chunk_frames must be at least twice overlap_frames plus one, "
            f"got chunk_frames={chunk_frames} and overlap_frames={overlap_frames}"
        )
    with av.open(path) as container:
        stream = container.streams.video[0]
        stream.thread_type = "AUTO"
        time_base = stream.time_base
        frame_rate = stream.average_rate or stream.guessed_rate
        frames: list[NDArray[np.float32]] = []
        pts: list[int] = []
        # 前のチャンクを渡した後に読んだフレームの数。
        # 重なりとして持ち越したフレームだけが残っている時に、
        # 同じフレームをもう一度チャンクとして渡さないために数える。
        fresh = 0
        for index, frame in enumerate(container.decode(stream)):
            frames.append(to_rgb(frame))
            pts.append(frame_pts(frame, index, time_base, frame_rate))
            fresh += 1
            if len(frames) == chunk_frames:
                chunk = Chunk(np.stack(frames), list(pts))
                # `yield`で止まっている間、つまり呼び出し側がこのチャンクを推論している間も、
                # ローカル変数は生き続ける。
                # 先に重なりの分だけへ切り詰めておき、
                # 入力のフレームをチャンクとリストの2重に持たないようにする。
                keep = len(frames) - overlap_frames
                frames = frames[keep:]
                pts = pts[keep:]
                fresh = 0
                yield chunk
                del chunk
        if fresh > 0:
            yield Chunk(np.stack(frames), list(pts))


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


class ChunkStitcher:
    """重ねて処理したチャンクを、重なりを混ぜながら1本のフレーム列へつなぐ。

    チャンクの末尾の重なりは次のチャンクが来るまで手元に残し、
    次のチャンクの先頭と混ぜてから渡す。
    最後のチャンクの末尾は`finish`で渡す。
    """

    def __init__(self, overlap_frames: int) -> None:
        self._overlap_frames = overlap_frames
        self._tail: Chunk | None = None

    def push(self, chunk: Chunk) -> Chunk:
        """処理したチャンクを受け取り、書き出してよいフレームを返す。"""
        frames = chunk.frames
        pts = chunk.pts
        if self._tail is not None:
            overlap = len(self._tail.pts)
            if pts[:overlap] != self._tail.pts:
                raise ValueError(
                    "chunk does not start with the previous chunk's tail: "
                    f"expected {self._tail.pts}, got {pts[:overlap]}"
                )
            weight = crossfade_weights(overlap).reshape(-1, 1, 1, 1)
            blended = self._tail.frames * weight + frames[:overlap] * (
                np.float32(1) - weight
            )
            frames = np.concatenate([blended, frames[overlap:]]).astype(
                np.float32, copy=False
            )
        keep = max(0, len(pts) - self._overlap_frames)
        # 重なりとして混ぜた先頭は既に確定しているので、
        # 次のチャンクと混ぜる末尾には含めない。
        keep = max(keep, len(self._tail.pts) if self._tail is not None else 0)
        # スライスのままだとチャンク全体を参照し続けるので、
        # 末尾の数フレームだけを複製して、
        # 次のチャンクの推論中にチャンク全体がRAMに残らないようにする。
        self._tail = Chunk(frames[keep:].copy(), pts[keep:])
        return Chunk(frames[:keep], pts[:keep])

    def finish(self) -> Chunk | None:
        """手元に残っている最後のチャンクの末尾を返す。"""
        tail = self._tail
        self._tail = None
        return tail


def crossfade_weights(overlap: int) -> NDArray[np.float32]:
    """重なりの各フレームで、前のチャンクに掛ける重み。

    次のチャンクには`1 - 重み`を掛ける。
    両端の0と1を除いた半周期のコサインで、
    前のチャンクから次のチャンクへ滑らかに移す。
    """
    position = np.arange(1, overlap + 1, dtype=np.float64) / (overlap + 1)
    return (0.5 + 0.5 * np.cos(np.pi * position)).astype(np.float32)


class LosslessAv1Writer:
    """フレームをSVT-AV1の10-bitロスレスで逐次書き出し、元動画の音声も入れる。

    SVT-AV1が受け付けるのは4:2:0だけなので、
    RGBからYUVへの変換と色差の間引きの後がロスレスになる。
    YUVはBT.709のlimited rangeにして、その旨をタグとして書く。

    元動画の音声ストリームは全て引き継ぐ。
    OpusかVorbisならパケットをそのままコピーし、
    それ以外はデコードしてOpusへエンコードし直す。
    """

    def __init__(
        self,
        path: str,
        source_path: str,
        source: SourceInfo,
        width: int,
        height: int,
        preset: int,
    ) -> None:
        if width % 2 != 0 or height % 2 != 0:
            raise ValueError(f"SVT-AV1 requires even dimensions, got {width}x{height}")
        self._output = av.open(path, mode="w", format="webm")
        try:
            self._audio_input = av.open(source_path)
            try:
                self._video = self._add_video_stream(source, width, height, preset)
                audio_streams = list(self._audio_input.streams.audio)
                # 元の音声ストリームの番号から、コピーする先の出力のストリーム。
                self._copied_audio: dict[int, Stream] = {}
                # 元の音声ストリームの番号から、Opusへエンコードし直す出力のストリーム。
                self._encoded_audio: dict[int, av.AudioStream] = {}
                for stream in audio_streams:
                    self._add_audio_stream(stream)
                self._audio_packets: Iterator[av.Packet[Stream]] = (
                    self._audio_input.demux(*audio_streams)
                    if audio_streams
                    else iter(())
                )
                self._pending_audio: av.Packet[Stream] | None = None
                # エンコーダを開いてヘッダを書くところまで済ませる。
                # 音声のチャンネル配置をOpusが扱えないような失敗を、
                # 重い推論を始める前に表に出すためである。
                self._output.start_encoding()
            except BaseException:
                self._audio_input.close()
                raise
        except BaseException:
            self._output.close()
            raise

    def _add_video_stream(
        self, source: SourceInfo, width: int, height: int, preset: int
    ) -> av.VideoStream:
        stream = self._output.add_stream(
            "libsvtav1", rate=source.frame_rate, time_base=source.time_base
        )
        # PyAVの型スタブはコーデック名のLiteral一覧にlibsvtav1を持たないため、
        # 音声や字幕のストリームも含む共用体が返る扱いになる。
        if not isinstance(stream, av.VideoStream):
            raise TypeError(f"libsvtav1 stream is not a video stream: {type(stream)}")
        stream.width = width
        stream.height = height
        stream.pix_fmt = "yuv420p10le"
        stream.bit_rate = 0
        stream.codec_context.colorspace = Colorspace.ITU709.value
        stream.codec_context.color_range = ColorRange.MPEG.value
        stream.codec_context.color_primaries = ColorPrimaries.BT709.value
        stream.codec_context.color_trc = ColorTrc.BT709.value
        stream.options = {"preset": str(preset), "svtav1-params": "lossless=1"}
        return stream

    def _add_audio_stream(self, source: av.AudioStream) -> None:
        """元動画の音声ストリームに対応する出力のストリームを作る。"""
        if source.codec_context.codec.canonical_name in webm_audio_codecs:
            self._copied_audio[source.index] = self._output.add_stream_from_template(
                source
            )
            return
        layout = source.codec_context.layout
        stream = self._output.add_stream("libopus", rate=48000, layout=layout.name)
        stream.bit_rate = opus_bit_rate_per_channel * len(layout.channels)
        self._encoded_audio[source.index] = stream

    def write(self, chunk: Chunk) -> None:
        for rgb, pts in zip(chunk.frames, chunk.pts, strict=True):
            # 読み込みと同じく`gbrpf32le`を経由させて、
            # 16-bitへ丸めずに浮動小数点のままYUVへ変換する。
            frame = av.VideoFrame.from_ndarray(
                np.ascontiguousarray(np.clip(rgb, 0, 1), dtype=np.float32),
                format="gbrpf32le",
            ).reformat(
                format="yuv420p10le",
                dst_colorspace=Colorspace.ITU709,
                dst_color_range=ColorRange.MPEG,
                dst_color_trc=ColorTrc.BT709,
                dst_color_primaries=ColorPrimaries.BT709,
            )
            frame.pts = pts
            frame.time_base = self._video.time_base
            self._mux_video(self._video.encode(frame))

    def _mux_video(self, packets: Sequence[av.Packet[av.VideoStream]]) -> None:
        for packet in packets:
            # 映像のパケットより前の時刻の音声を先に入れて、
            # 音声と映像を交互に並べる。
            # まとめて後から入れるとmuxerがその間の映像を全て抱え込む。
            if packet.pts is not None:
                self._mux_audio_until(float(packet.pts * packet.time_base))
            self._output.mux(packet)

    def _mux_audio_until(self, seconds: float) -> None:
        while True:
            packet = self._pending_audio or next(self._audio_packets, None)
            self._pending_audio = None
            if packet is None:
                return
            # demuxが最後に返す中身の無いパケットは時刻を持たない。
            # デコードし直すストリームでは、デコーダに残ったフレームを出させるのに使う。
            if packet.dts is not None:
                time = packet.pts if packet.pts is not None else packet.dts
                if time * packet.time_base > seconds:
                    self._pending_audio = packet
                    return
            self._mux_audio(packet)

    def _mux_audio(self, packet: av.Packet[Stream]) -> None:
        index = packet.stream.index
        encoded = self._encoded_audio.get(index)
        if encoded is None:
            if packet.dts is not None:
                packet.stream = self._copied_audio[index]
                self._output.mux(packet)
            return
        # デコードしたフレームは元の時刻を持っているので、
        # エンコーダがOpusの48kHzと決まったフレーム長へ変換しても時刻は引き継がれる。
        for frame in packet.decode():
            if isinstance(frame, av.AudioFrame):
                self._output.mux(encoded.encode(frame))

    def close(self) -> None:
        try:
            self._mux_video(self._video.encode(None))
            self._mux_audio_until(math.inf)
            for encoded in self._encoded_audio.values():
                self._output.mux(encoded.encode(None))
        finally:
            self._audio_input.close()
            self._output.close()

    def abort(self) -> None:
        """書きかけのまま閉じる。ファイルの後始末は呼び出し側が行う。"""
        try:
            self._audio_input.close()
        finally:
            self._output.close()

    def __enter__(self) -> Self:
        return self

    def __exit__(
        self,
        exc_type: type[BaseException] | None,
        _exc_value: BaseException | None,
        _traceback: TracebackType | None,
    ) -> None:
        if exc_type is None:
            self.close()
        else:
            self.abort()
