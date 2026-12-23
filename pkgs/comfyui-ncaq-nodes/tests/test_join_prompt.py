"""タグの並びと文をつなぐモジュールの単体テスト。"""

import pytest

from core.join_prompt import join_tags_and_sentences


@pytest.mark.parametrize(
    "tags",
    ["masterpiece, best quality, 1girl", "masterpiece, 1girl, ", "", "  "],
)
@pytest.mark.parametrize("sentences", ["", " \n"])
def test_keeps_tags_without_sentences(tags: str, sentences: str) -> None:
    """文が空ならタグの並びを書いたまま返す。"""
    assert join_tags_and_sentences(tags, sentences) == tags


@pytest.mark.parametrize(
    "tags",
    [
        "masterpiece, @big chungus",
        "masterpiece, @big chungus, ",
        "masterpiece, @big chungus,\n",
    ],
)
def test_joins_with_period(tags: str) -> None:
    """`. `で区切り、タグの末尾に残った区切りの`,`や空白は落とす。"""
    assert (
        join_tags_and_sentences(tags, "An anime girl smiles.\n")
        == "masterpiece, @big chungus. An anime girl smiles."
    )


def test_does_not_repeat_period() -> None:
    """タグの並びが既にピリオドで終わっていれば重ねない。"""
    assert (
        join_tags_and_sentences("1girl, ...", "She sighs.") == "1girl, ... She sighs."
    )


@pytest.mark.parametrize("tags", ["", " , \n"])
def test_returns_sentences_without_tags(tags: str) -> None:
    """タグが無ければ文だけを返す。"""
    assert join_tags_and_sentences(tags, " A girl smiles. ") == "A girl smiles."
