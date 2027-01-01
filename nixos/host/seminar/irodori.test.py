import array
import datetime
import http.client
import io
import json
import wave

from nspawn_network import can_connect, network_of
from test_driver.machine import NspawnMachine


def test(
    irodori: NspawnMachine,
    peer: NspawnMachine,
    address: str,
    port: int,
    model: str,
    voice: str,
    allowed_sources: list[str],
    stranger: str,
    check_command: str,
) -> None:
    """`allowed_sources`は、繋いでよいホストとコンテナのアドレスです。
    `check_command`は、実機のMackerelのチェックのコマンドです。
    """

    def speak(text: str, options: dict[str, str]) -> bytes:
        """OpenAIのクライアントと同じ形の要求を送って、音声のファイルの中身を返します。"""
        connection = http.client.HTTPConnection(
            address, port, timeout=120, source_address=(allowed_sources[0], 0)
        )
        try:
            connection.request(
                "POST",
                "/v1/audio/speech",
                json.dumps(
                    {
                        "model": model,
                        "input": text,
                        "voice": voice,
                        # 結果が毎回変わらないように、乱数の種を決めます。
                        "seed": 1,
                    }
                    | options
                ),
                {"Content-Type": "application/json"},
            )
            response = connection.getresponse()
            body = response.read()
            assert response.status == 200, body
        finally:
            connection.close()
        return body

    def speak_wave(text: str) -> wave.Wave_read:
        return wave.open(io.BytesIO(speak(text, {"response_format": "wav"})), "rb")

    irodori.start()
    peer.start()
    # サーバはモデルを読み込み終えてから待ち受けます。
    irodori.wait_for_unit("irodori.service")
    irodori.wait_for_open_port(port, "::1", timeout=datetime.timedelta(seconds=60))
    peer.wait_until_succeeds(f"ping -c 1 -W 1 {address}")

    with network_of(peer):
        for source in allowed_sources:
            assert can_connect(address, port, source), source
        assert not can_connect(address, port, stranger)

    peer.succeed(check_command)

    with network_of(peer):
        unspecified = speak("はい。", {})
        short = speak_wave("はい。")
        # 複数の文は、声を登録していないと断られます。
        long = speak_wave("おかえりなさい。リビングの照明をつけて、暖房を入れました。")
    # 形式を指定しないと、Oggに入ったOpusで返ります。
    assert unspecified.startswith(b"OggS"), unspecified[:64]
    assert b"OpusHead" in unspecified[:64], unspecified[:64]
    assert short.getframerate() == 48000
    # 文章の長さに応じた音声が、無音ではない中身で返ります。
    assert short.getnframes() < long.getnframes()
    samples = array.array("h", long.readframes(long.getnframes()))
    assert max(samples) > 1000, max(samples)
