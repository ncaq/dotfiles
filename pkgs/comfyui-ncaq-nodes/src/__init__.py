# ComfyUIが読み込む入口。
#
# ComfyUIは`custom_nodes/`直下のディレクトリを1つのパッケージとして読み、
# ここの`NODE_CLASS_MAPPINGS`に載っているクラスをノードとして登録する。
# ノードはモジュールごとに書いて、ここで1つにまとめる。
#
# ノードごとにディレクトリを分けないのは、
# 翻訳のような複数のノードが使うモジュールを、
# 普通の相対importで共有するためである。
#
# ノードのクラスはComfyUIが求める名前を並べる枠で、状態を持たない。
# 処理はモジュールの関数に書き、クラスからは`staticmethod`で呼ぶ。
# 本体のLoadImageを継承する`LoadImageOptional`だけは、基底に合わせてメソッドで書く。
from typing import Final

from . import (
    join_prompt,
    load_image_optional,
    rewrite_edit_prompt,
    save_svt_av1,
    seedvr2_streaming,
    translate_text,
)

# ノードは提供せず、読み込んだ時に本体のSaveImageを包む副作用だけを持つ。
from . import optimize_saved_png as optimize_saved_png

NODE_CLASS_MAPPINGS: Final[dict[str, type]] = {
    **join_prompt.NODE_CLASS_MAPPINGS,
    **load_image_optional.NODE_CLASS_MAPPINGS,
    **rewrite_edit_prompt.NODE_CLASS_MAPPINGS,
    **save_svt_av1.NODE_CLASS_MAPPINGS,
    **seedvr2_streaming.NODE_CLASS_MAPPINGS,
    **translate_text.NODE_CLASS_MAPPINGS,
}
NODE_DISPLAY_NAME_MAPPINGS: Final[dict[str, str]] = {
    **join_prompt.NODE_DISPLAY_NAME_MAPPINGS,
    **load_image_optional.NODE_DISPLAY_NAME_MAPPINGS,
    **rewrite_edit_prompt.NODE_DISPLAY_NAME_MAPPINGS,
    **save_svt_av1.NODE_DISPLAY_NAME_MAPPINGS,
    **seedvr2_streaming.NODE_DISPLAY_NAME_MAPPINGS,
    **translate_text.NODE_DISPLAY_NAME_MAPPINGS,
}
# `save_svt_av1.py`が出す警告をトーストで表示するフロントエンド拡張。
WEB_DIRECTORY: Final = "./web"
