# 指示文を英語へ翻訳するモジュール。
#
# 同じコンテナで動く`llama-server`のPLaMo 3 Translateへ投げる。
# サーバの設定は`nixos/host/bullet/comfyui/translate.nix`にある。
#
# 翻訳できなかった時は例外にして、呼び出したノードのエラーにする。
# 原文で続けると、翻訳が効いていないことに生成結果を見るまで気付けない。
import functools
import http.client
import json
import os
from contextlib import closing
from enum import StrEnum
from http import HTTPStatus
from typing import Final, Literal, TypedDict

from .json_value import JsonValue

# 1回の翻訳を待つ秒数。CPUで推論するので長い指示では数秒かかる。
TIMEOUT_SECONDS: Final = 60


class Context(StrEnum):
    """翻訳する文の用途。

    呼び出し側には自由な文を書かせず、ここにある用途から選ばせる。
    用途ごとの文はsystemメッセージになるので、
    ワークフローから任意の文を渡せると訳文を好きな方向へ誘導できてしまう。
    """

    GENERIC = "generic"
    VIDEO = "video"
    IMAGE_EDIT = "image-edit"
    ANIMA = "anima"
    ANIMA_EDIT = "anima-edit"


def reference(context: Context) -> str:
    """翻訳モデルへ渡す参照文脈の英文を返す。

    PLaMo 3 Translateのチャットテンプレートは、
    systemメッセージの本文を訳さない参照文脈として扱う。
    何のための文なのかを英語で渡すと訳語の選び方が変わる。
    例えば「ジト目」は、文脈が無いと`jito eyes`と音訳され、文脈を渡すと`half-lidded eyes`になった。
    """
    match context:
        case Context.GENERIC:
            return (
                "This is a prompt for a generative AI model "
                "that creates anime-style images or videos."
            )
        case Context.VIDEO:
            return (
                "This is a prompt for an AI video generation model. "
                "It describes the motion in an anime-style video clip."
            )
        case Context.IMAGE_EDIT:
            return (
                "This is an instruction for an AI image editing model "
                "that edits an anime-style illustration of characters."
            )
        # Animaのプロンプトはタグの後ろに文をつなぐ形で、訳すのは文の部分だけである。
        # 文はタグで書きにくい位置関係や動作を補う。
        case Context.ANIMA:
            return (
                "This is part of a prompt for Anima, an AI model "
                "that generates anime-style illustrations. "
                "It describes the scene in natural language, "
                "such as the positions and actions of characters and objects."
            )
        # `anima-edit`は指示した箇所だけを変える編集ではなく、
        # 元の画像を下敷きに画像全体を描き直す。
        # 文は変更の指示ではなく、描き直した後の画像の姿を書く。
        case Context.ANIMA_EDIT:
            return (
                "This is part of a prompt for Anima, an AI model "
                "that redraws an existing anime-style illustration. "
                "It describes in natural language how the whole image "
                "should look after being redrawn."
            )


class Message(TypedDict):
    role: Literal["system", "user"]
    content: str


class ChatTemplateKwargs(TypedDict):
    target_lang: Literal["en"]


class RequestBody(TypedDict):
    messages: list[Message]
    chat_template_kwargs: ChatTemplateKwargs
    temperature: int


def request_body(text: str, reference_text: str) -> RequestBody:
    """`/v1/chat/completions`へ送る本体を組み立てる。"""
    return {
        "messages": [
            {"role": "system", "content": reference_text},
            {"role": "user", "content": text},
        ],
        # 訳す先は英語に固定する。
        # 省略するとモデルが言語を判定して逆へ訳すので、英語で書いた指示が日本語になる。
        "chat_template_kwargs": {"target_lang": "en"},
        # 同じ指示は同じ訳文にして、`lru_cache`が返す訳文と訳し直した結果を揃える。
        "temperature": 0,
    }


def json_object(value: JsonValue, message: str) -> dict[str, JsonValue]:
    if not isinstance(value, dict):
        raise TypeError(message)
    return value


def non_empty_list(value: JsonValue, message: str) -> list[JsonValue]:
    if not isinstance(value, list):
        raise TypeError(message)
    if not value:
        raise ValueError(message)
    return value


def translated_text(payload: JsonValue) -> str:
    """`/v1/chat/completions`のレスポンスから訳文を取り出す。

    形が違えばどこで壊れているのか分かるように例外にする。
    型が違えば`TypeError`、型は合っていても値が使えなければ`ValueError`にする。
    """
    response = json_object(payload, "llama-server returned an invalid response")
    choices = non_empty_list(
        response.get("choices"), "llama-server returned invalid choices"
    )
    choice = json_object(choices[0], "llama-server returned an invalid choice")
    # 訳文が上限で切れた時は`length`になる。
    # 途中までの訳は使わずに失敗にする。
    finish_reason = choice.get("finish_reason")
    if finish_reason != "stop":
        raise ValueError(f"llama-server stopped with {finish_reason!r}")
    message = json_object(
        choice.get("message"), "llama-server returned an invalid message"
    )
    content = message.get("content")
    if not isinstance(content, str):
        raise TypeError("llama-server returned non-text translation data")
    translated = content.strip()
    if not translated:
        raise ValueError("llama-server returned an empty translation")
    return translated


def post_chat_completion(body: RequestBody) -> tuple[int, bytes]:
    """翻訳サーバへ本体をPOSTして、ステータスとレスポンスの本体を返す。"""
    # `localhost:8189`のようなホストとポート。
    # スキームはここで固定して、平文のHTTP以外へは繋がない。
    authority = os.environ["PLAMO_TRANSLATE_AUTHORITY"]
    with closing(
        http.client.HTTPConnection(authority, timeout=TIMEOUT_SECONDS)
    ) as connection:
        connection.request(
            "POST",
            "/v1/chat/completions",
            body=json.dumps(body),
            headers={"Content-Type": "application/json"},
        )
        response = connection.getresponse()
        return response.status, response.read()


# 同じ指示のままseedだけ変えて生成を試す時に、訳し直さずに済ませる。
# ComfyUIは入力の変わらないノードの出力を使い回すが、
# ノードの中から呼ぶ翻訳は、seedが変わるたびに走り直す。
# 例外は覚えないので、失敗した翻訳は次の呼び出しでやり直し、
# 一時的な失敗をComfyUIの再起動まで引きずらない。
@functools.lru_cache(maxsize=256)
def request_translation(text: str, reference_text: str) -> str:
    """参照文脈の英文を付けて、翻訳サーバへテキストを訳させる。"""
    status, response_body = post_chat_completion(request_body(text, reference_text))
    if status != HTTPStatus.OK:
        # 本体は例外へ入れない。
        # サーバが入力をそのまま含めて返すと、指示文がログへ出てしまう。
        # 拒否の理由は`llama-server`が自分のログへ出すので、
        # 同じコンテナのjournal(`machine-log comfyui`)で追える。
        raise RuntimeError(
            f"llama-server returned {status} ({len(response_body)} bytes)"
        )
    payload: JsonValue = json.loads(response_body)
    return translated_text(payload)


def translate_to_english(text: str, context: Context) -> str:
    """テキストを英語へ翻訳する。

    ASCIIだけで書かれた文は英語とみなして、翻訳サーバへ送らずに前後の空白だけ落として返す。
    それ以外は元の言語をモデルが判定するので、日本語でも英語の原文でもそのまま渡してよい。
    """
    # 英語で書いた指示も、タグを並べたプロンプトもASCIIに収まる。
    # 翻訳モデルを通すと時間がかかるうえに、
    # `1girl`のようなタグや`(smile:1.2)`のような重みの書き方を、書いたまま保つ保証も無い。
    #
    # 判定はASCIIかどうかだけにして、英語を全て拾うことは狙わない。
    # 日本語を英語と誤って素通しすると、翻訳が効かないまま生成が進んでしまうが、
    # 英語を翻訳へ回しても遅くなるだけで結果は変わらないからである。
    # アクセント付きの文字やスマートクォートを含む英文は翻訳へ回る。
    #
    # ローマ字で書いた日本語もASCIIなので素通しになる。
    # `jitome`のようなDanbooruのタグはローマ字そのものなので、書いたまま渡す方が意図に合う。
    if text.isascii():
        return text.strip()
    # `lru_cache`は包んだ関数の引数の型を消すので、型のある入口をここに分けている。
    return request_translation(text, reference(context))


def translate_instruction(text: str, context_name: str) -> str:
    """ノードが受け取ったままの指示文と用途の名前を、確かめてから英語へ翻訳する。

    ComfyUIから届く用途の名前は実行時の文字列なので、ここで`Context`にする。
    選択肢に無い名前は`ValueError`になり、サーバへは何も送らない。
    """
    context = Context(context_name)
    # 空白だけの指示文は訳すものが無いので、サーバへ送らずに空文字列を返す。
    if not text.strip():
        return ""
    return translate_to_english(text, context)
