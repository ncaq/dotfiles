# ComfyUI本体にもtorchにも触れないモジュールをまとめたパッケージ。
#
# 1つ上の`__init__.py`は全てのノードをimportするので、
# 読み込むだけでGPUを持つ実行環境が要る。
# ここだけは`tests/`のpytestが`core`という名前の素のパッケージとしてimportできる。
# 中のモジュール同士は相対importで参照するので、
# ComfyUIから読まれた時もpytestから読まれた時も同じように解決できる。
