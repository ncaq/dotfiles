# 動画を保存するノードが共有する、出力ファイルの置き場所と後始末。
#
# 書きかけのファイルは仮の名前に書き、書き終えてから本来の名前へ差し替える。
# 出力ディレクトリを見ている側に、途中までしか書かれていない動画を掴ませないためである。
from collections.abc import Generator
from contextlib import contextmanager
from dataclasses import dataclass
from pathlib import Path
from typing import Literal, TypedDict

import folder_paths

from .core.lossless_av1 import VIDEO_SUFFIX


@dataclass(frozen=True)
class VideoOutput:
    """保存する動画1本の置き場所。"""

    path: Path
    # 書きかけの間だけ使う仮の名前。
    partial_path: Path
    # 出力ディレクトリから見た、置き場所のサブディレクトリ。
    subfolder: str


def reserve_video_output(filename_prefix: str, width: int, height: int) -> VideoOutput:
    """本体のSaveImageと同じ規則で、次に使う連番のファイル名を決める。"""
    output_dir, filename, counter, subfolder, _ = folder_paths.get_save_image_path(
        filename_prefix, folder_paths.get_output_directory(), width, height
    )
    stem = f"{filename}_{counter:05}_"
    return VideoOutput(
        path=Path(output_dir) / f"{stem}{VIDEO_SUFFIX}",
        partial_path=Path(output_dir) / f"{stem}.partial{VIDEO_SUFFIX}",
        subfolder=subfolder,
    )


@contextmanager
def writing(output: VideoOutput) -> Generator[Path, None, None]:
    """書き込み先の仮のパスを貸し出し、`with`を正常に抜けたら本来の名前へ差し替える。

    例外で抜けた時は、書きかけのファイルを消す。
    中断の例外でも消すので、`BaseException`で受ける。
    """
    try:
        yield output.partial_path
        output.partial_path.replace(output.path)
    except BaseException:
        output.partial_path.unlink(missing_ok=True)
        raise


class SavedVideo(TypedDict):
    filename: str
    subfolder: str
    type: Literal["output"]
    format: Literal["video/webm"]


class VideoPreviews(TypedDict):
    gifs: list[SavedVideo]


class VideoResult(TypedDict):
    """出力ノードの戻り値。フロントエンドは`gifs`に並べた動画をノードの上で再生する。"""

    ui: VideoPreviews


def video_result(output: VideoOutput) -> VideoResult:
    return {
        "ui": {
            "gifs": [
                {
                    "filename": output.path.name,
                    "subfolder": output.subfolder,
                    "type": "output",
                    "format": "video/webm",
                }
            ]
        }
    }
