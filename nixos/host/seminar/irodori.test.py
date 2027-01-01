import array
import datetime
import http.client
import io
import json
import wave

from nspawn_network import can_connect, network_of
from test_driver.machine import NspawnMachine


def speak(server: tuple[str, int], source: str, text: str) -> wave.Wave_read:
    """`source`のアドレスから、OpenAIのクライアントと同じ形の要求を送ります。"""
    connection = http.client.HTTPConnection(
        *server, timeout=120, source_address=(source, 0)
    )
    try:
        connection.request(
            "POST",
            "/v1/audio/speech",
            # 結果が毎回変わらないように、乱数の種を決めます。
            json.dumps(
                {"input": text, "voice": "none", "response_format": "wav", "seed": 1}
            ),
            {"Content-Type": "application/json"},
        )
        response = connection.getresponse()
        body = response.read()
        assert response.status == 200, body
    finally:
        connection.close()
    return wave.open(io.BytesIO(body), "rb")


def test(
    irodori: NspawnMachine,
    peer: NspawnMachine,
    address: str,
    port: int,
    host: str,
    stranger: str,
    check_command: str,
) -> None:
    """`host`は、繋いでよいホストのアドレスです。
    `check_command`は、実機のMackerelのチェックのコマンドです。
    """
    irodori.start()
    peer.start()
    # サーバはモデルを読み込み終えてから待ち受けます。
    irodori.wait_for_unit("irodori.service")
    irodori.wait_for_open_port(port, "::1", timeout=datetime.timedelta(seconds=60))
    peer.wait_until_succeeds(f"ping -c 1 -W 1 {address}")

    with network_of(peer):
        assert can_connect(address, port, host)
        assert not can_connect(address, port, stranger)

    peer.succeed(check_command)

    with network_of(peer):
        short = speak((address, port), host, "はい。")
        long = speak(
            (address, port),
            host,
            "明日の東京は朝から晴れて、暖かい一日になるでしょう。",
        )
    assert short.getframerate() == 48000
    # 文章の長さに応じた音声が、無音ではない中身で返ります。
    assert short.getnframes() < long.getnframes()
    samples = array.array("h", long.readframes(long.getnframes()))
    assert max(samples) > 1000, max(samples)
