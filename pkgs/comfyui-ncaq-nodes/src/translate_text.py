# 指示文を英語へ翻訳するテキストノード。
# MiniMax H3やQwen-Imageの指示文は英語と中国語で書く前提なので、
# 日本語で書いた指示をワークフロー内で英語へ変換してから渡す用途。
# 言語は自動判定なので日本語でも英語原文の直接入力でも良い。
# 英語で書いた場合はほぼそのまま通過する。
#
# 翻訳に失敗した場合は原文で続けずに、ノードのエラーにする。
# 原文で続けると、翻訳が効いていないことに生成結果を見るまで気付けない。
from typing import Final

from comfy.comfy_types import IO, ComfyNodeABC, InputTypeDict

from .core.translate import Context, translate_to_english

# `context`を繋がなかった時の用途。
# 用途を決め打ちできないノードなので、生成モデル向けの指示文だということだけを伝える。
DEFAULT_CONTEXT: Final = Context.GENERIC


class TranslateTextToEnglish(ComfyNodeABC):
    @classmethod
    def INPUT_TYPES(cls) -> InputTypeDict:
        return {
            "required": {
                "text": (IO.STRING, {"multiline": True, "default": ""}),
            },
            # 既存のワークフローは`text`しか持たないので、省略できるようにする。
            "optional": {
                # 何のための文なのかを選ぶ。
                # 翻訳モデルが訳語を選ぶ時の参照文脈になり、訳文には含まれない。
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
        if not text.strip():
            return ("",)
        # 選択肢に無い名前は`Context`が`ValueError`にするので、サーバへは届かない。
        return (translate_to_english(text, Context(context)),)


NODE_CLASS_MAPPINGS: Final = {"TranslateTextToEnglish": TranslateTextToEnglish}

NODE_DISPLAY_NAME_MAPPINGS: Final = {
    "TranslateTextToEnglish": "Translate Text to English"
}
