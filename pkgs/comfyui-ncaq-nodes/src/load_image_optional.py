# 画像を選ばないことも許可するLoadImage。
# 選択肢の先頭に(none)を追加した以外は本家LoadImageと同じ。
# (none)のままなら出力はNoneになり、
# 接続先のoptional入力へは未接続と同じ扱いで渡る。
#
# MiniMaxH3ImageToVideoのlast_frameのような任意入力に対して、
# ノードのバイパス操作なしで、
# 「画像が指定してあれば有効、なければ無効」を実現するためのもの。
#
# 継承元の`nodes.LoadImage`はComfyUI本体のクラスで型注釈が無く、
# `load_image`や`IS_CHANGED`を呼ぶだけでstrictのUnknown系が出る。
# 上流に型が付くまではこのファイルでだけ落とす。
# pyright: reportUnknownArgumentType=none
# pyright: reportUnknownMemberType=none
# pyright: reportUnknownVariableType=none

from typing import Final, Literal

import nodes
import torch

NONE_CHOICE: Final = "(none)"


class LoadImageOptional(nodes.LoadImage):
    # 戻り値の型は、本体のLoadImage.INPUT_TYPESから推論される型をそのまま書いている。
    # 上流が形を変えると型検査がここで落ちるので、実行する前に気付ける。
    @classmethod
    def INPUT_TYPES(cls) -> dict[str, dict[str, tuple[list[str], dict[str, bool]]]]:
        base = super().INPUT_TYPES()
        files, options = base["required"]["image"]
        # 本体が返した辞書は書き換えずに、選択肢を足した新しい辞書を返す。
        return {
            **base,
            "required": {
                **base["required"],
                "image": ([NONE_CHOICE, *files], options),
            },
        }

    FUNCTION = "load_image_optional"

    def load_image_optional(
        self, image: str
    ) -> tuple[torch.Tensor, torch.Tensor] | tuple[None, None]:
        if image == NONE_CHOICE:
            return (None, None)
        return self.load_image(image)

    @classmethod
    def IS_CHANGED(cls, image: str) -> str:
        if image == NONE_CHOICE:
            return NONE_CHOICE
        return super().IS_CHANGED(image)

    # 戻り値の型は基底のLoadImage.VALIDATE_INPUTSに合わせる。
    # 検証を通った場合はTrueだけを返す契約なので、
    # boolまで広げるとオーバライドとして基底より緩くなってしまう。
    @classmethod
    def VALIDATE_INPUTS(cls, image: str) -> str | Literal[True]:
        if image == NONE_CHOICE:
            return True
        return super().VALIDATE_INPUTS(image)


NODE_CLASS_MAPPINGS: Final = {"LoadImageOptional": LoadImageOptional}

NODE_DISPLAY_NAME_MAPPINGS: Final = {"LoadImageOptional": "Load Image (Optional)"}
