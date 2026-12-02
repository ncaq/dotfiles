"""`merge`を小さな合成のGGUFで検査する。"""

from collections.abc import Mapping, Sequence
from contextlib import closing
from pathlib import Path
from types import MappingProxyType
from typing import Final

import gguf
import numpy as np
import pytest
from merge_gguf_nextn.merge import MergeError, merge, same_bytes
from numpy.typing import NDArray

ARCH: Final = "test"
MAIN_BLOCKS: Final = 2
# Q8_0のようなブロック単位の量子化は最後の次元が32の倍数でないと書き出せない。
WIDTH: Final = 32

type Tensors = Mapping[str, NDArray[np.float32]]
type Arrays = Mapping[str, Sequence[int]]

NO_ARRAYS: Final[Arrays] = MappingProxyType({})


def _layer(index: int, seed: float) -> Tensors:
    return {
        f"blk.{index}.attn_q.weight": np.full(
            (4, WIDTH), seed + index, dtype=np.float32
        ),
        f"blk.{index}.attn_norm.weight": np.full(
            (WIDTH,), seed - index, dtype=np.float32
        ),
    }


def _shared(seed: float) -> Tensors:
    return {
        "token_embd.weight": np.arange(4 * WIDTH, dtype=np.float32).reshape(4, WIDTH)
        + seed,
        "output_norm.weight": np.ones((WIDTH,), dtype=np.float32),
    }


def _eh_proj() -> NDArray[np.float32]:
    return np.full((8, 2 * WIDTH), 7.0, dtype=np.float32)


def _write(
    path: Path,
    *,
    block_count: int,
    recurrent: Sequence[bool],
    nextn: int | None,
    tensors: Tensors,
    arrays: Arrays = NO_ARRAYS,
    qtype: gguf.GGMLQuantizationType = gguf.GGMLQuantizationType.F32,
) -> None:
    with closing(gguf.GGUFWriter(path, ARCH)) as writer:
        writer.add_string("general.name", "fixture")
        writer.add_uint32(f"{ARCH}.block_count", block_count)
        writer.add_array(f"{ARCH}.attention.recurrent_layers", recurrent)
        for key, values in arrays.items():
            writer.add_array(key, values)
        if nextn is not None:
            writer.add_uint32(f"{ARCH}.nextn_predict_layers", nextn)
        for name, data in tensors.items():
            if qtype == gguf.GGMLQuantizationType.F32:
                writer.add_tensor(name, data)
            else:
                writer.add_tensor(
                    name, gguf.quants.quantize(data, qtype), raw_dtype=qtype
                )
        writer.write_header_to_file()
        writer.write_kv_data_to_file()
        writer.write_tensors_to_file()


def _main_file(
    path: Path,
    *,
    arrays: Arrays = NO_ARRAYS,
    qtype: gguf.GGMLQuantizationType = gguf.GGMLQuantizationType.F32,
) -> Path:
    _write(
        path,
        block_count=MAIN_BLOCKS,
        recurrent=(True, False),
        nextn=None,
        tensors={**_shared(0.0), **_layer(0, 1.0), **_layer(1, 1.0)},
        arrays=arrays,
        qtype=qtype,
    )
    return path


def _draft_file(
    path: Path,
    *,
    shared_seed: float = 0.0,
    recurrent: Sequence[bool] = (True, False, False),
    block_count: int = MAIN_BLOCKS + 1,
    qtype: gguf.GGMLQuantizationType = gguf.GGMLQuantizationType.F32,
) -> Path:
    _write(
        path,
        block_count=block_count,
        recurrent=recurrent,
        nextn=1,
        tensors={
            **_shared(shared_seed),
            **_layer(2, 5.0),
            "blk.2.nextn.eh_proj.weight": _eh_proj(),
        },
        qtype=qtype,
    )
    return path


def _value(reader: gguf.GGUFReader, key: str) -> object:
    field = reader.get_field(key)
    assert field is not None
    return field.contents()


def test_appends_nextn_layers_and_extends_metadata(tmp_path: Path) -> None:
    out = tmp_path / "out.gguf"
    merge(_main_file(tmp_path / "main.gguf"), _draft_file(tmp_path / "draft.gguf"), out)

    reader = gguf.GGUFReader(out)
    assert _value(reader, gguf.Keys.General.ARCHITECTURE) == ARCH
    assert _value(reader, "general.name") == "fixture"
    assert _value(reader, f"{ARCH}.block_count") == 3
    assert _value(reader, f"{ARCH}.nextn_predict_layers") == 1
    assert _value(reader, f"{ARCH}.attention.recurrent_layers") == [True, False, False]

    assert [tensor.name for tensor in reader.tensors] == [
        "token_embd.weight",
        "output_norm.weight",
        "blk.0.attn_q.weight",
        "blk.0.attn_norm.weight",
        "blk.1.attn_q.weight",
        "blk.1.attn_norm.weight",
        "blk.2.attn_q.weight",
        "blk.2.attn_norm.weight",
        "blk.2.nextn.eh_proj.weight",
    ]
    expected = {
        **_shared(0.0),
        **_layer(0, 1.0),
        **_layer(1, 1.0),
        **_layer(2, 5.0),
        "blk.2.nextn.eh_proj.weight": _eh_proj(),
    }
    for tensor in reader.tensors:
        np.testing.assert_array_equal(tensor.data, expected[tensor.name])


@pytest.mark.parametrize(
    "qtype",
    [
        gguf.GGMLQuantizationType.F32,
        gguf.GGMLQuantizationType.BF16,
        gguf.GGMLQuantizationType.Q8_0,
    ],
)
def test_preserves_tensor_encoding(
    tmp_path: Path, qtype: gguf.GGMLQuantizationType
) -> None:
    # BF16や量子化されたテンソルは、
    # `GGUFReader`がバイト単位の形をした`uint8`の配列として返す。
    # 本番で渡すBF16もこの経路を通るので、
    # 型と要素単位の形と中身がそのまま写ることを確かめる。
    main_path = _main_file(tmp_path / "main.gguf", qtype=qtype)
    draft_path = _draft_file(tmp_path / "draft.gguf", qtype=qtype)
    out = tmp_path / "out.gguf"
    merge(main_path, draft_path, out)

    inputs = {
        tensor.name: tensor
        for path in (draft_path, main_path)
        for tensor in gguf.GGUFReader(path).tensors
    }
    for tensor in gguf.GGUFReader(out).tensors:
        source = inputs[tensor.name]
        assert tensor.tensor_type == qtype
        assert tensor.tensor_type == source.tensor_type
        np.testing.assert_array_equal(tensor.shape, source.shape)
        np.testing.assert_array_equal(tensor.data, source.data)


def test_rejects_draft_from_other_model(tmp_path: Path) -> None:
    with pytest.raises(MergeError, match="token_embd"):
        merge(
            _main_file(tmp_path / "main.gguf"),
            _draft_file(tmp_path / "draft.gguf", shared_seed=1.0),
            tmp_path / "out.gguf",
        )


def test_rejects_per_layer_array_disagreeing_with_main(tmp_path: Path) -> None:
    with pytest.raises(MergeError, match="recurrent_layers"):
        merge(
            _main_file(tmp_path / "main.gguf"),
            _draft_file(tmp_path / "draft.gguf", recurrent=(False, False, False)),
            tmp_path / "out.gguf",
        )


def test_rejects_per_layer_array_missing_from_draft(tmp_path: Path) -> None:
    # 本体にだけある層ごとの配列は伸ばせないので、
    # まとめると`block_count`と配列の長さが食い違う。
    with pytest.raises(MergeError, match="head_count_kv"):
        merge(
            _main_file(
                tmp_path / "main.gguf",
                arrays={f"{ARCH}.attention.head_count_kv": (4, 4)},
            ),
            _draft_file(tmp_path / "draft.gguf"),
            tmp_path / "out.gguf",
        )


def test_rejects_block_count_mismatch(tmp_path: Path) -> None:
    with pytest.raises(MergeError, match="層数"):
        merge(
            _main_file(tmp_path / "main.gguf"),
            _draft_file(
                tmp_path / "draft.gguf",
                recurrent=(True, False, False, False),
                block_count=MAIN_BLOCKS + 2,
            ),
            tmp_path / "out.gguf",
        )


def test_rejects_main_that_already_has_nextn(tmp_path: Path) -> None:
    draft = _draft_file(tmp_path / "draft.gguf")
    with pytest.raises(MergeError, match="既にNextN層"):
        merge(draft, draft, tmp_path / "out.gguf")


def test_same_bytes_compares_every_chunk() -> None:
    a = np.arange(10, dtype=np.float32)
    assert same_bytes(a, a.copy(), chunk_bytes=12)
    # 最後のチャンクだけが違う場合も見逃さない。
    assert not same_bytes(a, np.append(a[:-1], np.float32(-1.0)), chunk_bytes=12)
    assert not same_bytes(a, a[:-1], chunk_bytes=12)


def test_removes_partial_output_on_failure(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    def fail(*_args: object, **_kwargs: object) -> None:
        raise OSError("書き込めません")

    monkeypatch.setattr(gguf.GGUFWriter, "write_tensor_data", fail)
    out = tmp_path / "out.gguf"
    with pytest.raises(OSError, match="書き込めません"):
        merge(
            _main_file(tmp_path / "main.gguf"),
            _draft_file(tmp_path / "draft.gguf"),
            out,
        )
    assert not out.exists()
