import datetime
import json
import socket
import wave
from typing import Any

from nspawn_network import can_connect, network_of
from test_driver.machine import NspawnMachine


def send_event(
    connection: socket.socket, kind: str, data: dict[str, Any], payload: bytes = b""
) -> None:
    """Wyomingのイベントを1つ送ります。JSONの行の後に、音声のバイト列が続く形です。"""
    header = {"type": kind, "data": data, "payload_length": len(payload)}
    connection.sendall(json.dumps(header).encode() + b"\n" + payload)


def transcribe(
    address: tuple[str, int], source: str, rate: int, width: int, audio: bytes
) -> str:
    """モノラルのPCMを`source`のアドレスから送って、認識した文章を返します。"""
    audio_format = {"rate": rate, "width": width, "channels": 1}
    with (
        socket.create_connection(
            address, timeout=120, source_address=(source, 0)
        ) as connection,
        connection.makefile("rb") as stream,
    ):
        send_event(connection, "transcribe", {"language": "ja"})
        send_event(connection, "audio-start", audio_format)
        send_event(connection, "audio-chunk", audio_format, audio)
        send_event(connection, "audio-stop", {})
        # 応答のデータは、JSONの行の後の`data_length`バイトにあります。
        header: dict[str, Any] = json.loads(stream.readline())
        data: dict[str, Any] = json.loads(stream.read(header["data_length"]))
    assert header["type"] == "transcript", header
    return data["text"].strip()


def test(
    whisper: NspawnMachine,
    peer: NspawnMachine,
    address: str,
    port: int,
    allowed_sources: list[str],
    stranger: str,
    check_command: str,
    speech_file: str,
) -> None:
    """`allowed_sources`は、繋いでよいホストとコンテナのアドレスです。
    `check_command`は、実機のMackerelのチェックのコマンドです。
    `speech_file`は、日本語を読み上げたモノラルのWAVです。
    """
    whisper.start()
    peer.start()
    # サーバはモデルを読み込み終えてから待ち受けます。
    whisper.wait_for_unit("wyoming-faster-whisper-main.service")
    whisper.wait_for_open_port(port, "::1", timeout=datetime.timedelta(seconds=60))
    peer.wait_until_succeeds(f"ping -c 1 -W 1 {address}")

    with network_of(peer):
        for source in allowed_sources:
            assert can_connect(address, port, source), source
        assert not can_connect(address, port, stranger)

    peer.succeed(check_command)

    with wave.open(speech_file, "rb") as speech:
        rate, width = speech.getframerate(), speech.getsampwidth()
        audio = speech.readframes(speech.getnframes())
    with network_of(peer):
        server, source = (address, port), allowed_sources[0]
        text = transcribe(server, source, rate, width, audio)
        # Whisperは、声の無い区間を落とさないと、無音にも決まり文句を返します。
        silence = transcribe(server, source, rate, width, bytes(3 * rate * width))
    assert text
    assert silence == "", silence

    # 同じサーバの他のログは残っていることを対照にします。
    journal = whisper.succeed(
        "journalctl --sync; journalctl --unit=wyoming-faster-whisper-main --output=cat"
    )
    assert "INFO:faster_whisper:Processing audio" in journal, journal
    assert text not in journal, journal
    # 監視のチェックは数分ごとに繋ぐので、そのたびにエラーを書かせてはいけません。
    assert "Traceback" not in journal, journal
