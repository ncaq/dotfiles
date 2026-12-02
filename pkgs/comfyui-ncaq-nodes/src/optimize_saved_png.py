# ComfyUI標準のSaveImageが書き出したPNGを、保存後にoxipngで縮めるだけのモジュール。
#
# ノードは足さず、`save_images`を包む副作用だけを持つ。
# PNGを出す経路のほとんどは本体側のSaveImageなので、
# 自作ノードを増やしてもワークフローを書き換えなければ効果がない。
#
# 本体へパッチを当てる方法もあるが、
# 包むだけなら保存処理の中身が変わっても追随が要らない。
#
# 戻り値の形が変わるなど上流の変更でここが壊れた時は、
# 例外を握り潰さずにノードを失敗させる。
# PNGは本体の保存処理が書き終えた後なので失われず、
# 黙ってPNGが縮まなくなるより、壊れたことにすぐ気付ける方を選ぶ。
# ComfyUIはノードの例外をtracebackごとログに出し、画面にも表示する。
#
# 包む対象の`nodes.SaveImage.save_images`はComfyUI本体の関数で型注釈が無く、
# 参照するだけでstrictのUnknown系が出る。
# 上流に型が付くまではこのファイルでだけ落とす。
# pyright: reportUnknownArgumentType=none
# pyright: reportUnknownMemberType=none
# pyright: reportUnknownVariableType=none

from pathlib import Path
from typing import Any

import nodes

from .core.optimize_png import start_optimize_png

original_save_images = nodes.SaveImage.save_images


def save_images(self: nodes.SaveImage, *args: Any, **kwargs: Any) -> dict[str, Any]:
    # 本体のSaveImage.save_imagesには型注釈が無く、
    # 辞書リテラルからの推論のまま受けるとuiの中身を辿れない。
    # ここの`Any`は他の型に置き換えられない。
    # 引数を`object`にすると本体の推論済みシグネチャへ渡せず、
    # 戻り値をTypedDictにすると本体の推論結果から代入できないうえ、
    # この関数を`nodes.SaveImage.save_images`へ差し戻す代入も通らなくなる。
    result: dict[str, Any] = original_save_images(self, *args, **kwargs)
    # PreviewImageもSaveImageを継承していて、こちらは一時ディレクトリへ書く。
    # すぐ消える画像を縮めても仕方がないので、出力ディレクトリの分だけ扱う。
    # 属性が無い時に既定値で済ませると、
    # 上流が名前を変えた時に黙って最適化をしなくなるので、直接読む。
    if self.type != "output":
        return result
    for image in result["ui"]["images"]:
        start_optimize_png(
            Path(self.output_dir) / image["subfolder"] / image["filename"]
        )
    return result


# ruffは`setattr`の第2引数が定数なら属性への代入で書けと言う(B010)が、
# `save_images.optimize_png_wrapped = True`は、
# 関数オブジェクトに無い属性への代入としてpyrightが型エラーにする。
# 両方を満たす書き方が無いので、
# 型検査を通る`setattr`を残してB010だけをこの行で抑制する。
setattr(save_images, "optimize_png_wrapped", True)  # noqa: B010

# ComfyUI-Managerによる再読み込みなどでこのモジュールが二度読まれると、
# 何もしなければ包んだ関数を更に包んで1枚のPNGへoxipngを二重に走らせてしまう。
# 目印を見て、既に包んであれば差し替えない。
if not getattr(nodes.SaveImage.save_images, "optimize_png_wrapped", False):
    nodes.SaveImage.save_images = save_images
