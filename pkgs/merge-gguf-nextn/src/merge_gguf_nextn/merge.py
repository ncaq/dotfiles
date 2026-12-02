"""本体のGGUFとNextN層だけを持つGGUFを1つのGGUFへまとめる。

ggml-orgはQwen3.8-27Bを変換する時に、
MTPのドラフトヘッドであるNextN層を`mtp-*.gguf`として本体から切り離して配っている。
llama.cppは`-md`で別ファイルのドラフトヘッドを読めるが、
OllamaのModelfileにはドラフトを指定する構文が無いため、
同じGGUFの中に入っていないとOllamaからは投機的デコーディングが使えない。

ドラフトヘッドのGGUFは本体と同じアーキテクチャのメタデータを持ち、
`block_count`は本体の層数にNextN層の数を足した値になっている。
NextN層のテンソルは本体の最後の層の次の番号の`blk.N.`で始まる。
本体と共有する埋め込みや出力のテンソルも一緒に入っているが、
それは本体のものをそのまま使う。

まとめたファイルは、
本体のメタデータのうち層数と層ごとの配列だけをドラフトヘッドの値へ差し替え、
NextN層の数を足したものになる。
テンソルは本体の全ての後ろへ、ドラフトヘッドのNextN層を並べる。
変換時にNextN層を捨てずに本体と一緒に書き出した場合と同じ形である。
"""

from collections.abc import Mapping
from contextlib import closing
from dataclasses import dataclass
from pathlib import Path
from typing import Final

import gguf
import numpy as np
from numpy.typing import NDArray


class MergeError(Exception):
    """本体とドラフトヘッドが同じモデルから作られた組として噛み合わない。"""


@dataclass(frozen=True)
class _LayerCounts:
    """本体とドラフトヘッドがそれぞれ数えている層の数。"""

    main: int
    # NextN層の分まで数えているので、まとめた後の層の数でもある。
    draft: int


@dataclass(frozen=True)
class _MergedModel:
    """まとめたGGUFへ書く中身。"""

    arch: str
    endianess: gguf.GGUFEndian
    fields: tuple[gguf.ReaderField, ...]
    tensors: tuple[gguf.ReaderTensor, ...]


def merge(main_path: Path, draft_path: Path, output_path: Path) -> None:
    """`main_path`の本体へ`draft_path`のNextN層を足したGGUFを`output_path`へ書く。"""
    merged = _merged_model(
        gguf.GGUFReader(main_path), main_path, gguf.GGUFReader(draft_path), draft_path
    )
    try:
        with closing(
            gguf.GGUFWriter(output_path, merged.arch, endianess=merged.endianess)
        ) as writer:
            _write(writer, merged)
    except BaseException:
        # 途中まで書いたファイルを完成品と取り違えないように消す。
        output_path.unlink(missing_ok=True)
        raise


def _merged_model(
    main: gguf.GGUFReader,
    main_path: Path,
    draft: gguf.GGUFReader,
    draft_path: Path,
) -> _MergedModel:
    """本体とドラフトヘッドが噛み合うことを確かめて、まとめたGGUFの中身を決める。"""
    arch = _architecture(main, main_path)
    if _architecture(draft, draft_path) != arch:
        raise MergeError("本体とドラフトヘッドのアーキテクチャが違います")
    block_count_key = f"{arch}.block_count"
    nextn_key = f"{arch}.nextn_predict_layers"
    counts = _layer_counts(main, draft, block_count_key, nextn_key)
    replacements = {
        **_extended_per_layer_fields(main, draft, arch, counts),
        block_count_key: _required_field(draft, block_count_key),
        nextn_key: _required_field(draft, nextn_key),
    }
    return _MergedModel(
        arch=arch,
        endianess=main.endianess,
        fields=_merged_fields(main, replacements),
        tensors=(*main.tensors, *_nextn_tensors(main, draft, counts)),
    )


def _architecture(reader: gguf.GGUFReader, path: Path) -> str:
    field = reader.get_field(gguf.Keys.General.ARCHITECTURE)
    if field is None:
        raise MergeError(f"{path}にアーキテクチャのメタデータがありません")
    return str(field.contents())


def _required_field(reader: gguf.GGUFReader, key: str) -> gguf.ReaderField:
    field = reader.get_field(key)
    if field is None:
        raise MergeError(f"`{key}`がありません")
    return field


def _uint(reader: gguf.GGUFReader, key: str) -> int | None:
    field = reader.get_field(key)
    return None if field is None else int(field.contents())


def _layer_counts(
    main: gguf.GGUFReader, draft: gguf.GGUFReader, block_count_key: str, nextn_key: str
) -> _LayerCounts:
    """層の数を読み、ドラフトヘッドが本体の次の層からのNextN層を持つことを確かめる。"""
    counts = _LayerCounts(
        main=int(_required_field(main, block_count_key).contents()),
        draft=int(_required_field(draft, block_count_key).contents()),
    )
    if _uint(main, nextn_key):
        raise MergeError("本体が既にNextN層を持っています")
    nextn_layers = _uint(draft, nextn_key)
    if not nextn_layers:
        raise MergeError("ドラフトヘッドにNextN層がありません")
    if counts.draft != counts.main + nextn_layers:
        raise MergeError(
            f"ドラフトヘッドの層数{counts.draft}が"
            f"本体の層数{counts.main}とNextN層の数{nextn_layers}の和と一致しません"
        )
    return counts


def _is_per_layer_array(field: gguf.ReaderField, arch: str, layers: int) -> bool:
    """`layers`の数だけ要素を持つ、アーキテクチャのメタデータの配列かを返す。"""
    return (
        field.name.startswith(f"{arch}.")
        and field.types[0] == gguf.GGUFValueType.ARRAY
        and len(field.data) == layers
    )


def _extended_per_layer_fields(
    main: gguf.GGUFReader, draft: gguf.GGUFReader, arch: str, counts: _LayerCounts
) -> dict[str, gguf.ReaderField]:
    """層ごとの値を並べた配列のうち、ドラフトヘッドの値へ差し替えるものを返す。

    Qwen3.8の`attention.recurrent_layers`のように、
    層の数だけ要素を持つ配列はNextN層の分だけ伸ばす必要がある。
    """
    extended = {
        field.name: field
        for field in draft.fields.values()
        if _is_per_layer_array(field, arch, counts.draft)
    }
    for field in extended.values():
        _check_extends_main(main, field, counts.main)
    # 本体の層の数だけ要素を持つ配列がドラフトヘッドで伸びていない時も失敗にする。
    # そのまま本体の値を写すと、
    # `block_count`だけが増えて配列の長さと食い違うためである。
    not_extended = next(
        (
            field.name
            for field in main.fields.values()
            if _is_per_layer_array(field, arch, counts.main)
            and field.name not in extended
        ),
        None,
    )
    if not_extended is not None:
        raise MergeError(
            f"本体の層ごとの配列`{not_extended}`がドラフトヘッドで伸びていません"
        )
    return extended


def _check_extends_main(
    main: gguf.GGUFReader, draft_field: gguf.ReaderField, main_layers: int
) -> None:
    """ドラフトヘッドの層ごとの配列の、本体の層に当たる前半が本体と一致することを確かめる。

    違うモデルの組を黙ってまとめないようにする。
    """
    main_field = main.get_field(draft_field.name)
    if main_field is None:
        raise MergeError(f"本体に層ごとの配列`{draft_field.name}`がありません")
    main_values: list[object] = list(main_field.contents())
    draft_values: list[object] = list(draft_field.contents())
    if len(main_values) != main_layers or draft_values[:main_layers] != main_values:
        raise MergeError(
            f"層ごとの配列`{draft_field.name}`の本体の層に当たる値が本体と一致しません"
        )


def _merged_fields(
    main: gguf.GGUFReader, replacements: Mapping[str, gguf.ReaderField]
) -> tuple[gguf.ReaderField, ...]:
    """本体のメタデータを、`replacements`にあるキーだけ差し替えて返す。"""
    return (
        *(
            replacements.get(field.name, field)
            for field in main.fields.values()
            # アーキテクチャと`GGUF.`で始まる仮想的なフィールドはwriterが自分で書く。
            if field.name != gguf.Keys.General.ARCHITECTURE
            and not field.name.startswith("GGUF.")
        ),
        # 本体に無かったキー、つまりNextN層の数を後ろへ足す。
        *(field for name, field in replacements.items() if name not in main.fields),
    )


def _nextn_tensors(
    main: gguf.GGUFReader, draft: gguf.GGUFReader, counts: _LayerCounts
) -> tuple[gguf.ReaderTensor, ...]:
    """ドラフトヘッドのテンソルのうち、本体の後ろへ足すNextN層のものを返す。

    残りは本体と共有するテンソルで、本体のものと同じかを確かめるだけで足さない。
    """
    prefixes = tuple(f"blk.{index}." for index in range(counts.main, counts.draft))
    main_tensors = {tensor.name: tensor for tensor in main.tensors}
    if any(name.startswith(prefixes) for name in main_tensors):
        raise MergeError("本体が既にNextN層の番号のテンソルを持っています")
    nextn = tuple(
        tensor for tensor in draft.tensors if tensor.name.startswith(prefixes)
    )
    if not nextn:
        raise MergeError("ドラフトヘッドにNextN層のテンソルがありません")
    for tensor in draft.tensors:
        if not tensor.name.startswith(prefixes):
            _check_shared_tensor(main_tensors.get(tensor.name), tensor)
    return nextn


def _check_shared_tensor(
    counterpart: gguf.ReaderTensor | None, tensor: gguf.ReaderTensor
) -> None:
    """ドラフトヘッドが持つ本体と共有のテンソルが、本体のものとバイト単位で同じか確かめる。

    埋め込みや出力のテンソルが一致すれば、
    両者が同じ重みを同じ方法で変換したものだと分かる。
    別のモデルや別の版のドラフトヘッドを足すと、
    ロードはできても受理率が落ちるだけで誤りに気付けない。
    """
    if counterpart is None:
        raise MergeError(f"ドラフトヘッドのテンソル`{tensor.name}`が本体にありません")
    if counterpart.tensor_type != tensor.tensor_type or not np.array_equal(
        counterpart.shape, tensor.shape
    ):
        raise MergeError(f"テンソル`{tensor.name}`の型か形が本体と違います")
    if not same_bytes(counterpart.data, tensor.data):
        raise MergeError(f"テンソル`{tensor.name}`の中身が本体と違います")


_COMPARE_CHUNK_BYTES: Final = 64 * 1024 * 1024


def same_bytes(
    a: NDArray[np.generic],
    b: NDArray[np.generic],
    chunk_bytes: int = _COMPARE_CHUNK_BYTES,
) -> bool:
    """2つの配列がバイト列として同じかを、少しずつ比べて確かめる。

    `np.array_equal`に丸ごと渡すと要素数と同じ大きさのbool配列を一度に確保する。
    Qwen3.8-27Bの埋め込みのテンソルはBF16で約2.5GBあり、
    ビルドのメモリのピークがその分だけ増えるので、
    `chunk_bytes`ずつ比べて最初に違ったところで打ち切る。
    """
    a_bytes = a.reshape(-1).view(np.uint8)
    b_bytes = b.reshape(-1).view(np.uint8)
    return a_bytes.size == b_bytes.size and all(
        np.array_equal(
            a_bytes[start : start + chunk_bytes], b_bytes[start : start + chunk_bytes]
        )
        for start in range(0, a_bytes.size, chunk_bytes)
    )


def _write(writer: gguf.GGUFWriter, merged: _MergedModel) -> None:
    for field in merged.fields:
        value_type = field.types[0]
        writer.add_key_value(
            field.name,
            field.contents(),
            value_type,
            sub_type=(
                field.types[-1] if value_type == gguf.GGUFValueType.ARRAY else None
            ),
        )
    for tensor in merged.tensors:
        writer.add_tensor_info(
            tensor.name,
            tensor.data.shape,
            tensor.data.dtype,
            tensor.data.nbytes,
            tensor.tensor_type,
        )
    writer.write_header_to_file()
    writer.write_kv_data_to_file()
    writer.write_ti_data_to_file()
    for tensor in merged.tensors:
        writer.write_tensor_data(tensor.data, tensor_endianess=merged.endianess)
