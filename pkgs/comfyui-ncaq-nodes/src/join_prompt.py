# タグの並びの後ろに自然言語の文をつなぐテキストノード。
# Animaのプロンプトで、
# 翻訳しないタグの欄と、日本語で書ける文の欄を分けるために使う。
#
# タグは`TranslateTextToEnglish`へ通さない。
# 翻訳モデルが`@`付きのアーティスト名や`score_7`や`(tag:1.5)`を、
# 書いたまま保つ保証が無いからである。
# 文の欄は`TranslateTextToEnglish`で英語にしてから`sentences`へ繋ぐ。
from typing import Final

from comfy.comfy_types import IO, ComfyNodeABC, InputTypeDict

from .core.join_prompt import join_tags_and_sentences


class JoinTagsAndSentences(ComfyNodeABC):
    @classmethod
    def INPUT_TYPES(cls) -> InputTypeDict:
        return {
            "required": {
                # 翻訳せずにそのまま使うタグの並び。
                "text": (IO.STRING, {"multiline": True, "default": ""}),
            },
            "optional": {
                # 繋がなかった時は空の文として扱う。
                "sentences": (IO.STRING, {"forceInput": True}),
            },
        }

    RETURN_TYPES = (IO.STRING,)
    RETURN_NAMES = ("prompt",)
    FUNCTION = "join"
    CATEGORY = "text"

    @staticmethod
    def join(text: str, sentences: str = "") -> tuple[str]:
        return (join_tags_and_sentences(text, sentences),)


NODE_CLASS_MAPPINGS: Final = {"JoinTagsAndSentences": JoinTagsAndSentences}

NODE_DISPLAY_NAME_MAPPINGS: Final = {"JoinTagsAndSentences": "Join Tags and Sentences"}
