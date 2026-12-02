"""`merge-gguf-nextn`コマンドの入口。"""

import argparse
import logging
import sys
from collections.abc import Sequence
from dataclasses import dataclass
from pathlib import Path

from merge_gguf_nextn.merge import MergeError, merge


@dataclass(frozen=True)
class _Arguments:
    main: Path
    draft: Path
    output: Path


def _parse_arguments(argv: Sequence[str] | None) -> _Arguments:
    parser = argparse.ArgumentParser(
        description="GGUFの本体へ、別ファイルで配られたMTPのNextN層を足します。",
    )
    parser.add_argument("main", type=Path, help="NextN層を持たない本体のGGUF")
    parser.add_argument("draft", type=Path, help="NextN層を持つドラフトヘッドのGGUF")
    parser.add_argument("output", type=Path, help="書き出すGGUF")
    # `Namespace`の属性は型を持たないので、ここで型のある形へ移す。
    namespace = parser.parse_args(argv)
    return _Arguments(
        main=namespace.main, draft=namespace.draft, output=namespace.output
    )


def main(argv: Sequence[str] | None = None) -> int:
    """コマンドを実行して終了コードを返す。`argv`を省略すると`sys.argv`を読む。"""
    arguments = _parse_arguments(argv)
    logging.basicConfig(level=logging.INFO)
    try:
        merge(arguments.main, arguments.draft, arguments.output)
    except MergeError as error:
        print(f"merge-gguf-nextn: {error}", file=sys.stderr)
        return 1
    return 0
