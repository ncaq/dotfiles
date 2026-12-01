# ワークフローの終わりでComfyUIが載せたままの重みをVRAMから降ろさせるノード。
#
# ComfyUIはsmart memoryで実行後もモデルをVRAMへ保持する。
# 同じモデルを連続で使う分には正しい挙動だが、
# bulletではOllamaが同じGPUを使う。
# 汎用モデルは32GiBのVRAMに対して28.8GiBあるので、
# ComfyUIが重みを掴んだままだとCUDAのOOMで載らない。
#
# ComfyUIのコンテナは`local.socketActivation`のオンデマンド起動で上がるが、
# 一度起動すると手で止めるまで動き続ける。
# `nixos/native-linux/container-socket-activation.nix`がアイドル停止を持たないのは、
# 生成の途中で止める誤爆の方が困るという判断による。
# アイドルが続けば`pkgs/comfyui-idle-free-memory`の常駐プロセスが降ろさせるが、
# それは最後の活動から一定の時間が経ってからで、使い終わった直後には空かない。
#
# 降ろすかどうかはトグルにする。
# 連続生成では毎回の載せ直しが効いてくるので、
# ブラウザからComfyUIを直接使う場合は保持したままの方が速い。
# 生成のたびに人が戻ってこないOpen WebUI経由でだけ有効にする。
#
# このノードは自分では降ろさず、
# `/free`のAPIと同じ`unload_models`のフラグをプロンプトのキューに立てるだけにする。
# 実行を受け持つワーカは、
# ワークフローを全て実行し終えた後にフラグを読んで`unload_all_models`を呼び、
# 続けて`gc.collect`と`soft_empty_cache`も呼ぶ。
# 常駐の`pkgs/comfyui-idle-free-memory`も`/free`で同じフラグを立てているので、
# 降ろし方が揃う。
#
# ノードの中で直接降ろさないのは、保存ノードの後に降ろすためである。
# ComfyUIは接続の順序でしか実行順を決められず、
# 標準のSaveImageは出力を持たないので、
# 保存ノードの後にノードを繋ぐことはできない。
# ノードの中で降ろすと、
# 降ろすのに失敗した時に保存前の生成物を失わないよう例外を握り潰す必要があった。
# フラグなら降ろすのは保存の後なので、失敗しても生成物は失われない。
# フラグを立てるのはロックの中で辞書へ代入するだけで、
# 失敗する余地もほぼ無い。
#
# IMAGEを素通しするのは、このノードを実行させるためである。
# ComfyUIは保存ノードのような出力ノードへ繋がっていないノードを実行しない。
# 既存のワークフローが保存ノードの手前へ挟んでいるので、
# 入出力の形はそのまま残す。
#
# ComfyUI本体の`PromptQueue.set_flag`には型注釈が無く、
# 呼ぶだけでstrictのUnknown系が出る。
# 上流に型が付くまではこのファイルでだけ落とす。
# pyright: reportUnknownMemberType=none

import sys

import torch
from server import PromptServer


class FreeVram:
    @classmethod
    def INPUT_TYPES(cls) -> dict[str, object]:
        return {
            "required": {
                "image": ("IMAGE",),
                # 既定は保持したままにする。
                # ブラウザから直接使う場合が既定で、
                # そちらでは降ろすと連続生成のたびに載せ直しになる。
                "enabled": ("BOOLEAN", {"default": False}),
            },
        }

    RETURN_TYPES: tuple[str] = ("IMAGE",)
    RETURN_NAMES: tuple[str] = ("image",)
    FUNCTION: str = "free"
    CATEGORY: str = "utils"

    def free(self, image: torch.Tensor, enabled: bool) -> tuple[torch.Tensor]:
        if enabled:
            PromptServer.instance.prompt_queue.set_flag("unload_models", True)
            # 降ろすよう指示したことをログに残す。
            # 次の生成が遅い時に、
            # 載せ直しが理由なのかどうかをジャーナルから判断できるようにする。
            print(
                "[FreeVram] 実行の終了後にモデルをVRAMから降ろすよう指示しました",
                file=sys.stderr,
            )
        return (image,)


NODE_CLASS_MAPPINGS: dict[str, type[FreeVram]] = {
    "FreeVram": FreeVram,
}

NODE_DISPLAY_NAME_MAPPINGS: dict[str, str] = {
    "FreeVram": "Free VRAM",
}
