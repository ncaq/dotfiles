# 保存したPNGを、画素を変えずに小さくし直すモジュール。
#
# ComfyUIのPNG保存はPillowの`compress_level=4`で、
# 生成の待ち時間を延ばさないよう圧縮を軽く済ませている。
# 画像は消さずに増えていく一方なので、
# 生成時間に比べれば無視できる時間で1割縮むなら縮めておきたい。
#
# oxipngは行フィルタの選び直しと再圧縮を試すだけで画素は変えないため、
# 差し替えても画像の中身は同じになる。
# 既定ではチャンクも落とさないので、
# ComfyUIがtEXtへ書くpromptとworkflowも残り、
# 画像をComfyUIへ投げ込んでワークフローを復元する使い方も壊れない。
import logging
import os
import subprocess
import threading
from pathlib import Path
from typing import Final

logger = logging.getLogger(__name__)

# oxipngの最適化レベル。
# ComfyUIが出力した4枚(1392x752から1536x1536、合計9.76MiB)での実測。
#
# - `-o 2`(既定): 11.66%減、4.8秒
# - `-o 5`: 12.30%減、8.2秒
# - `-o max`: 12.34%減、12.0秒
# - `-o max --fast --zopfli`: 12.63%減、151.3秒
# - `-o max --zopfli`: 12.63%減、163.9秒
#
# 削減率はレベルを上げてもほとんど伸びず、12%台で頭打ちになる。
# zopfliは`-o max`から更に0.3ポイント縮むだけで13倍の時間がかかり、
# `--fast`の有無でも結果が変わらなかったので使わない。
# それでも`-o max`を選ぶのは、
# 1枚3秒程度と生成にかかる数十秒から数分に対しては誤差だからで、
# 頭打ちの範囲で一番縮む設定を取っておく。
OPTIMIZE_LEVEL: Final = "max"


def start_optimize_png(path: Path) -> None:
    """`path`のPNGを可逆に縮めて置き換える作業を開始する。

    保存が終わった後に、バックグラウンドのスレッドでoxipngを回す。
    複数枚の最適化は直列化せずに並べて走らせる。
    oxipngが1枚に使うCPUは`-o max`でも5コア程度で、
    生成中に遊んでいる32スレッドのごく一部で済むため、
    何枚か並んでも取り合いにはならない。
    """
    threading.Thread(
        target=optimize_png,
        args=(path,),
        name=f"optimize-png-{path.name}",
        daemon=True,
    ).start()


def oxipng_command(source: Path, destination: Path) -> tuple[str, ...]:
    """`source`を縮めた結果を`destination`へ書くoxipngのコマンドラインを返す。

    `--interlace`の既定は`off`なので明示していない。
    """
    return (
        "oxipng",
        "--opt",
        OPTIMIZE_LEVEL,
        # 書き込み途中のファイルを掴まれないよう、oxipngには別名で書かせて、
        # 差し替えは`Path.replace`で自分で行う。
        "--out",
        str(destination),
        # 生成日時としての意味があるので、縮めた時刻で更新日時を上書きしない。
        "--preserve",
        str(source),
    )


def optimize_png(path: Path) -> None:
    # niceはLinuxではスレッド単位の属性で、子プロセスは生成元スレッドの値を継ぐ。
    # このスレッドだけを譲る側へ回して、oxipngが生成のCPUを奪わないようにする。
    os.nice(19)
    # 書きかけの名前は、
    # 保存する側が書きかけに使う`.partial`(`video_output.py`)と分けておく。
    # 名前を共有していると、同じパスへの保存がこのスレッドの生存中に走った時に、
    # 互いの一時ファイルを消し合ってしまう。
    partial = path.with_suffix(".oxipng-partial.png")
    try:
        before = path.stat().st_size
        # 成功時に出る統計は自前のログと重複するので捨てる。
        # `--quiet`だと失敗の理由まで消えてしまうため、
        # 黙らせるのではなく出力を受け取っておく。
        #
        # `S603`はsubprocessの呼び出しそのものを警告する。
        # oxipngの起動はこのモジュールの目的そのものなので、ここでだけ許可する。
        # 全体で落とすと、新しくプロセスを起動するコードを書いた時に何も言われなくなる。
        subprocess.run(  # noqa: S603
            oxipng_command(path, partial),
            check=True,
            stdout=subprocess.DEVNULL,
            stderr=subprocess.PIPE,
            text=True,
        )
        after = partial.stat().st_size
        partial.replace(path)
        logger.info("Optimized PNG: %s: %d -> %d bytes", path, before, after)
    # 元のPNGは既に保存されているので、ここで失敗しても生成はやり直させない。
    except subprocess.CalledProcessError as error:
        stderr: str = error.stderr
        logger.warning(
            "Failed to optimize PNG: %s: %s: %s", path, error, stderr.strip()
        )
    # 想定している失敗は、ファイルの読み書きとoxipngの起動の失敗だけである。
    # このスレッドで起きた例外は生成へ伝わらないので、
    # それ以外を広く捕まえても生成は守れず、tracebackを失うだけになる。
    # 捕まえなければ`threading.excepthook`がtraceback付きでstderrへ出す。
    except OSError as error:
        logger.warning("Failed to optimize PNG: %s: %s", path, error)
    finally:
        # 失敗した時に書きかけを残さない。成功していれば既に消えている。
        partial.unlink(missing_ok=True)
