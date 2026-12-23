# 指示文を英語へ翻訳するテキストノード。
# MiniMax H3やQwen-Imageの指示文は英語と中国語で書く前提で、
# Animaのテキストエンコーダは日本語を読めないので、
# 日本語で書いた指示をワークフロー内で英語へ変換してから渡す用途。
from typing import Final

from comfy.comfy_types import IO, ComfyNodeABC, InputTypeDict

from .core.translate import Context, translate_instruction

# `context`が無い時の用途。
# 用途を決め打ちできないノードなので、生成モデル向けの指示文だということだけを伝える。
DEFAULT_CONTEXT: Final = Context.GENERIC


class TranslateTextToEnglish(ComfyNodeABC):
    @classmethod
    def INPUT_TYPES(cls) -> InputTypeDict:
        return {
            "required": {
                "text": (IO.STRING, {"multiline": True, "default": ""}),
            },
            # `context`を持たないワークフローも動くように、省略できるようにする。
            "optional": {
                # 何のための文なのかを選ぶ。
                # 自由な文を書かせない理由は`core/translate.py`の`Context`に書いてある。
                "context": (
                    IO.COMBO,
                    {
                        "options": [context.value for context in Context],
                        "default": DEFAULT_CONTEXT.value,
                    },
                ),
            },
        }

    RETURN_TYPES = (IO.STRING,)
    RETURN_NAMES = ("english_text",)
    FUNCTION = "translate"
    CATEGORY = "text"

    @staticmethod
    def translate(text: str, context: str = DEFAULT_CONTEXT.value) -> tuple[str]:
        return (translate_instruction(text, context),)


NODE_CLASS_MAPPINGS: Final = {"TranslateTextToEnglish": TranslateTextToEnglish}

NODE_DISPLAY_NAME_MAPPINGS: Final = {
    "TranslateTextToEnglish": "Translate Text to English"
}
