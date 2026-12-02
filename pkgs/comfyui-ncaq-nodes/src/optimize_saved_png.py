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

import functools
from collections.abc import Callable, Iterator
from pathlib import Path
from typing import Final

import nodes

from .core.optimize_png import start_optimize_png

# 包んだ関数に付ける目印の属性の名前。
WRAPPED_MARKER: Final = "optimize_png_wrapped"


def saved_png_paths(saver: nodes.SaveImage, result: object) -> Iterator[Path]:
    """`save_images`の戻り値から、書き出されたPNGのパスを取り出す。

    本体の戻り値には型注釈が無いので、形を確かめながら読む。
    期待した形でなければ、黙って最適化をやめずに例外にする。
    """
    match result:
        case {"ui": {"images": [*images]}}:
            for image in images:
                match image:
                    case {"subfolder": str(subfolder), "filename": str(filename)}:
                        yield Path(saver.output_dir) / subfolder / filename
                    case _:
                        raise TypeError(
                            f"SaveImage returned an unexpected image entry: {image!r}"
                        )
        case _:
            raise TypeError("SaveImage returned an unexpected result")


def optimizing_saved_pngs[**P, R](save: Callable[P, R]) -> Callable[P, R]:
    """`SaveImage.save_images`を、保存したPNGの最適化を始めるように包む。"""

    # 引数は本体のシグネチャのまま通すので、上流が引数を増やしても追随が要らない。
    @functools.wraps(save)
    def save_and_optimize(*args: P.args, **kwargs: P.kwargs) -> R:
        result = save(*args, **kwargs)
        # メソッドとして呼ばれるので、先頭の引数がノードのインスタンスになる。
        saver = args[0] if args else None
        if not isinstance(saver, nodes.SaveImage):
            raise TypeError("save_images was called without a SaveImage instance")
        # PreviewImageもSaveImageを継承していて、こちらは一時ディレクトリへ書く。
        # すぐ消える画像を縮めても仕方がないので、出力ディレクトリの分だけ扱う。
        # 属性が無い時に既定値で済ませると、
        # 上流が名前を変えた時に黙って最適化をしなくなるので、直接読む。
        if saver.type == "output":
            for path in saved_png_paths(saver, result):
                start_optimize_png(path)
        return result

    # 属性への代入で書かずに`setattr`を使うのは、
    # 関数オブジェクトに無い属性への代入をpyrightが型エラーにするためである。
    # 名前を文字列リテラルではなく定数で渡すのは、
    # 目印を読む`getattr`と同じ名前を使うためと、
    # ruffが名前をリテラルで渡す`setattr`を属性への代入で書けと指摘する(B010)ためである。
    setattr(save_and_optimize, WRAPPED_MARKER, True)
    return save_and_optimize


# ComfyUI-Managerによる再読み込みなどでこのモジュールが二度読まれると、
# 何もしなければ包んだ関数を更に包んで1枚のPNGへoxipngを二重に走らせてしまう。
# 目印を見て、既に包んであれば差し替えない。
if not getattr(nodes.SaveImage.save_images, WRAPPED_MARKER, False):
    nodes.SaveImage.save_images = optimizing_saved_pngs(nodes.SaveImage.save_images)
