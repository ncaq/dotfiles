import datetime
import errno
import http.client
import json
import math
import socket
from typing import Any

from nspawn_network import can_connect, network_of
from polling import wait_for
from test_driver.machine import NspawnMachine

# モデルが1度に計算できる長さ。
MAX_TOKENS = 512


def embed(
    server: tuple[str, int], source: str, model: str, texts: list[str]
) -> tuple[list[list[float]], int]:
    """`source`のアドレスから、Open WebUIと同じ形の要求を送ります。

    ベクトルと、使われたトークンの数を返します。
    """
    connection = http.client.HTTPConnection(
        *server, timeout=120, source_address=(source, 0)
    )
    try:
        connection.request(
            "POST",
            "/v1/embeddings",
            json.dumps({"input": texts, "model": model}),
            {"Content-Type": "application/json"},
        )
        response = connection.getresponse()
        body = response.read()
        assert response.status == 200, body
    finally:
        connection.close()
    result: dict[str, Any] = json.loads(body)
    vectors = [item["embedding"] for item in result["data"]]
    return vectors, result["usage"]["prompt_tokens"]


def cosine(left: list[float], right: list[float]) -> float:
    dot = sum(x * y for x, y in zip(left, right, strict=True))
    return dot / (math.hypot(*left) * math.hypot(*right))


def test(
    gpuless: NspawnMachine,
    server: NspawnMachine,
    peer: NspawnMachine,
    address: str,
    port: int,
    model: str,
    allowed_sources: list[str],
    stranger: str,
    check_command: str,
) -> None:
    """`allowed_sources`は、繋いでよいホストとコンテナのアドレスです。
    `check_command`は、実機のMackerelのチェックのコマンドです。
    """
    gpuless.start()
    server.start()
    peer.start()

    server.wait_for_unit("llama-cpp.service")
    peer.wait_until_succeeds(f"ping -c 1 -W 1 {address}")
    # ユニットの起動が終わった時点で要求に答えられるので、再試行せずに1回で成功します。
    peer.succeed(check_command)

    with network_of(peer):
        for source in allowed_sources:
            assert can_connect(address, port, source), source
        assert not can_connect(address, port, stranger)

        target, source = (address, port), allowed_sources[0]
        (query, related, unrelated), _ = embed(
            target,
            source,
            model,
            [
                "query: 猫の好きな食べ物は何ですか",
                "passage: 猫は魚や鶏肉を好んで食べます。",
                "passage: 新幹線は東京と大阪を約2時間半で結びます。",
            ],
        )
        assert cosine(query, unrelated) < cosine(query, related)

        # 上限を超える入力が混ざっていても、要求の全体が失敗せず、先頭だけが使われます。
        head = "passage: " + "猫は魚を食べます。" * 200
        (first, second, short), tokens = embed(
            target,
            source,
            model,
            [head, head + "新幹線は速いです。" * 200, "passage: 猫"],
        )
        _, short_tokens = embed(target, source, model, ["passage: 猫"])
    assert tokens == 2 * MAX_TOKENS + short_tokens, (tokens, short_tokens)
    assert cosine(first, second) > 0.9999
    assert cosine(first, short) < 0.9999

    # 再起動を繰り返していることを、起動に失敗したことの確認にします。
    wait_for(
        lambda: int(gpuless.get_unit_property("llama-cpp.service", "NRestarts")),
        lambda restarts: restarts >= 1,
        datetime.timedelta(minutes=5),
    )
    journal = gpuless.succeed("journalctl --sync; journalctl --unit=llama-cpp")
    assert "invalid device: CUDA0" in journal, journal
    # 待ち受けているサーバでは同じアドレスに繋がることを対照にします。
    with network_of(server):
        assert can_connect("::1", port)
    with network_of(gpuless), socket.socket(socket.AF_INET6) as sock:
        assert sock.connect_ex(("::1", port)) == errno.ECONNREFUSED
