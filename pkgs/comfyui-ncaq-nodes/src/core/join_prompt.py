# タグの並びと自然言語の文を1つのプロンプトにつなぐモジュール。
#
# Animaの公式のモデルカードは、品質やアーティストのタグを先頭に置き、
# `. `で区切って文を続ける例を挙げている。
# `masterpiece, best quality, @big chungus. An anime girl with ...`
# https://huggingface.co/circlestone-labs/Anima
import string
from typing import Final

# タグの並びの末尾から落とす文字。
# タグは`, `で区切って並べるので、末尾に区切りが残っていることが多い。
TRAILING_SEPARATORS: Final = string.whitespace + ","


def join_tags_and_sentences(tags: str, sentences: str) -> str:
    """タグの並びの後ろに文をつなぐ。

    文が空ならタグの並びを書いたまま返す。
    文を書かない時は、このノードを通さない時と全く同じプロンプトになる。
    """
    body = sentences.strip()
    if not body:
        return tags
    head = tags.rstrip(TRAILING_SEPARATORS)
    if not head:
        return body
    # `...`のタグや、自分で文を書き終えた時のように、
    # 既にピリオドで終わっていれば重ねない。
    separator = " " if head.endswith(".") else ". "
    return head + separator + body
