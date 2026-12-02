# 日本語の編集指示を、Qwen-Image-2.1向けの英文の編集命令へ書き換えるノード。
#
# qwen-editワークフローの前段には元々TranslateTextToEnglishを置いていた。
# あれは翻訳するだけで、訳文の構造は元の文のままである。
# ノード自体は`translate_text.py`に残っていて、
# anime-videoとanime-video-extendのワークフローでは今も使っている。
# Qwen公式は翻訳ではなくリライトを前段に置いていて、
# 対象と属性と位置を明示し、変えない部分まで書き下した英文へ組み直す。
#
# Qwen-Image-Edit 2511の頃はOllamaの汎用モデルへ公式の規則を渡して書き換えていた。
# 2.1では公式がその役割のためにQwen3.5 9Bをfine-tuneしたPE-I2Iを配布しているので、
# それをComfyUIの中でCLIPとして読み、文章生成させる。
# 指示文での画像の呼び方が`<image1>`に変わったので、
# 2511向けの規則をそのまま使い続けることはできない。
# ComfyUIの外へ出ないので、
# 以前のようにComfyUIの重みを全て降ろしてOllamaの27Bを読み直す往復も無くなった。
#
# 画像も一緒に渡す。
# 「この子の服装を変えて」のような曖昧な指示でも、
# 画像を見て実際に着ている服を指した指示文に書き下せる。
#
# ComfyUI本体は型注釈をほとんど持たないので、
# CLIPのメソッドの型が決まらず、torchのスタブにも不明な部分がある。
# strictのUnknown系はこれらに触れる式を全て挙げてしまう。
# 上流に型が付くまではこのファイルでだけ落とす。
# pyright: reportUnknownArgumentType=none
# pyright: reportUnknownMemberType=none
# pyright: reportUnknownVariableType=none

import logging
import math
from collections.abc import Sequence
from pathlib import Path
from typing import Final

import comfy.utils
import torch
from comfy.comfy_types import IO, ComfyNodeABC, InputTypeDict
from comfy.sd import CLIP

from .core.rewrite import Size, build_prompt, canvas_size, parse_rewrite
from .core.translate import Context, translate_to_english

logger = logging.getLogger(__name__)

# 公式のシステムプロンプト。
# Qwen Research Licenseなのでリポジトリには置かず、
# `package.nix`がビルド時に公式リポジトリから配置する。
SYSTEM_PROMPT_PATH: Final = Path(__file__).with_name("system_prompt_edit.txt")

# 1枚あたりの画素数の上限。
# 公式の`pe_core.py`が学習時に合わせて入力画像を縮める上限と同じ値にする。
MAX_IMAGE_PIXELS: Final = 1024 * 1024

# 生成するトークン数の上限。
# 公式の`pe_core.py`の編集用の既定値に揃える。
# 思考が上限で切れると回答が無くなり翻訳へ退避することになるので、
# テキストの生成でしかない分を削って公式から外れる理由は無い。
MAX_NEW_TOKENS: Final = 24000


def image_size(image: torch.Tensor) -> Size:
    """`(枚数, 高さ, 幅, チャンネル)`のIMAGEの寸法を返す。"""
    return Size(width=int(image.shape[2]), height=int(image.shape[1]))


def prepare_image(image: torch.Tensor) -> torch.Tensor:
    """先頭の1枚をRGBにして、総画素が`MAX_IMAGE_PIXELS`を超えれば縮める。

    IMAGEは4チャンネルのこともあるのでアルファは落とす。
    公式もPillowで`convert("RGB")`してから渡している。
    """
    picture = image[:1, ..., :3]
    size = image_size(picture)
    pixels = size.width * size.height
    if pixels <= MAX_IMAGE_PIXELS:
        return picture
    scale = math.sqrt(MAX_IMAGE_PIXELS / pixels)
    resized: torch.Tensor = comfy.utils.common_upscale(
        picture.movedim(-1, 1),
        max(1, int(size.width * scale)),
        max(1, int(size.height * scale)),
        "lanczos",
        "disabled",
    )
    return resized.movedim(1, -1)


def generate_rewrite(
    clip: CLIP, text: str, images: Sequence[torch.Tensor], seed: int
) -> str:
    """PE-I2Iに書き換えさせた生成結果を、解析する前の文字列のまま返す。"""
    system_prompt = SYSTEM_PROMPT_PATH.read_text(encoding="utf-8").strip()
    prompt = build_prompt(system_prompt, text, len(images))
    tokens = clip.tokenize(prompt, images=list(images), min_length=1)
    # サンプリングの設定は公式の`pe_core.py`の編集用の値そのままである。
    # 公式は用途ごとに値が違う点を強調していて、
    # 特にpresence_penaltyは生成用の1.5に対して編集用は0になる。
    generated_ids = clip.generate(
        tokens,
        do_sample=True,
        max_length=MAX_NEW_TOKENS,
        temperature=1.0,
        top_k=20,
        top_p=0.95,
        min_p=0.0,
        repetition_penalty=1.0,
        presence_penalty=0.0,
        seed=seed,
    )
    generated: object = clip.decode(generated_ids)
    # 本体の`decode`には型注釈が無いので、文字列が返っていることをここで確かめる。
    if not isinstance(generated, str):
        raise TypeError(f"CLIP.decode returned {type(generated).__name__}, not str")
    return generated


def rewrite_instruction(
    text: str, clip: CLIP, seed: int, resolution: int, images: Sequence[torch.Tensor]
) -> tuple[str, Size]:
    """指示文を書き換えて、英文の編集命令と出力のキャンバスの寸法を返す。"""
    image_sizes = [image_size(image) for image in images]
    if not text.strip():
        return "", canvas_size(None, image_sizes, resolution)
    generated = generate_rewrite(
        clip, text, [prepare_image(image) for image in images], seed
    )
    # 翻訳へ退避するのは、PE-I2Iの回答を読めなかった時だけにする。
    # 思考が上限で切れるなど、確率的な生成では起こりうるためである。
    # 生成の側の失敗は上流のAPIの変更やVRAMの不足なので、
    # 翻訳で取り繕わずにノードのエラーにして気付けるようにする。
    # 翻訳にも失敗した時も、原文で続けずにノードのエラーにする。
    try:
        rewrite = parse_rewrite(generated)
    except ValueError as error:
        logger.warning("PE-I2Iの回答を読めなかったので翻訳へ退避します: %s", error)
        return (
            translate_to_english(text, Context.IMAGE_EDIT),
            canvas_size(None, image_sizes, resolution),
        )
    size = canvas_size(rewrite, image_sizes, resolution)
    # キャンバスの決め方は指示によって変わるので、何に従ったのかを残す。
    # 出力の寸法が編集する画像と違う時に、理由をジャーナルから追えるようにする。
    logger.info(
        "ratio_follow=%r wh_ratio=%r -> %dx%d",
        rewrite.ratio_follow,
        rewrite.wh_ratio,
        size.width,
        size.height,
    )
    return rewrite.prompt, size


class RewriteEditPrompt(ComfyNodeABC):
    @classmethod
    def INPUT_TYPES(cls) -> InputTypeDict:
        return {
            "required": {
                "text": (IO.STRING, {"multiline": True, "default": ""}),
                # PE-I2IのファイルをCLIPLoaderで読んだもの。
                "clip": (IO.CLIP, {}),
                # 公式どおりtemperature 1.0でサンプリングするので、
                # 同じ指示でも書き換えは毎回揺れる。
                # 生成のseedとは分けて固定値にしておくと、
                # 生成のseedだけ変える連打で書き換えまでやり直さずに済む。
                "seed": (
                    IO.INT,
                    {"default": 0, "min": 0, "max": 0xFFFFFFFFFFFFFFFF},
                ),
                # 出力の寸法を揃える総画素の平方根。
                # `TextEncodeQwenImage21`のresolutionと同じ値を渡す。
                # 1枚目に従う時にあちらが作るlatentと同じ寸法になる。
                "resolution": (
                    IO.INT,
                    {"default": 2048, "min": 32, "max": 4096, "step": 32},
                ),
            },
            # 番号は指示文の`<image1>`、`<image2>`に対応する。
            # 繋がっていない枠は詰めて数えるので、
            # 3枚目だけ繋ぐとそれが`<image2>`になる。
            # エンコード側の`TextEncodeQwenImage21`も同じ数え方をする。
            "optional": {
                "image1": (IO.IMAGE, {}),
                "image2": (IO.IMAGE, {}),
                "image3": (IO.IMAGE, {}),
            },
        }

    # 指示文に加えて、PE-I2Iが決めた出力のキャンバスの寸法を返す。
    # 空のlatentをこの寸法で作ってサンプリングする。
    RETURN_TYPES = (IO.STRING, IO.INT, IO.INT)
    RETURN_NAMES = ("english_text", "width", "height")
    FUNCTION = "rewrite"
    CATEGORY = "utils"

    @staticmethod
    def rewrite(
        text: str,
        clip: CLIP,
        seed: int,
        resolution: int,
        image1: torch.Tensor | None = None,
        image2: torch.Tensor | None = None,
        image3: torch.Tensor | None = None,
    ) -> tuple[str, int, int]:
        images = [image for image in (image1, image2, image3) if image is not None]
        prompt, size = rewrite_instruction(text, clip, seed, resolution, images)
        return (prompt, size.width, size.height)


NODE_CLASS_MAPPINGS: Final = {"RewriteEditPrompt": RewriteEditPrompt}

NODE_DISPLAY_NAME_MAPPINGS: Final = {"RewriteEditPrompt": "Rewrite Edit Prompt"}
