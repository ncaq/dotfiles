import datetime
import json
import socket
from typing import Any, BinaryIO

from nspawn_network import can_connect, network_of
from test_driver.machine import NspawnMachine

# 16kHz、16bit、モノラルのPCMです。
AUDIO_FORMAT = {"rate": 16000, "width": 2, "channels": 1}


def send_event(
    connection: socket.socket, kind: str, data: dict[str, Any], payload: bytes = b""
) -> None:
    """Wyomingのイベントを1つ送ります。JSONの行の後に、音声のバイト列が続く形です。"""
    header = {"type": kind, "data": data, "payload_length": len(payload)}
    connection.sendall(json.dumps(header).encode() + b"\n" + payload)


def read_event(stream: BinaryIO) -> tuple[str, dict[str, Any]]:
    """Wyomingのイベントを1つ読みます。データは、JSONの行の後の`data_length`バイトにあります。"""
    header: dict[str, Any] = json.loads(stream.readline())
    data: dict[str, Any] = json.loads(stream.read(header["data_length"]))
    return header["type"], data


def test(
    whisper: NspawnMachine,
    peer: NspawnMachine,
    address: str,
    port: int,
    allowed_sources: list[str],
    stranger: str,
    check_command: str,
) -> None:
    """`allowed_sources`は、繋いでよいホストとコンテナのアドレスです。
    `check_command`は、実機のMackerelのチェックのコマンドです。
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

    with (
        network_of(peer),
        socket.create_connection(
            (address, port), timeout=300, source_address=(allowed_sources[0], 0)
        ) as connection,
        connection.makefile("rb") as stream,
    ):
        send_event(connection, "transcribe", {"language": "ja"})
        send_event(connection, "audio-start", AUDIO_FORMAT)
        # 1秒の無音です。
        send_event(connection, "audio-chunk", AUDIO_FORMAT, bytes(16000 * 2))
        send_event(connection, "audio-stop", {})
        kind, data = read_event(stream)
    assert kind == "transcript", kind
    # Whisperは無音にも決まり文句を返すので、空にはなりません。
    text = data["text"].strip()
    assert text, data

    # 同じサーバの他のログは残っていることを対照にします。
    journal = whisper.succeed(
        "journalctl --sync; journalctl --unit=wyoming-faster-whisper-main --output=cat"
    )
    assert "INFO:faster_whisper:Processing audio" in journal, journal
    assert text not in journal, journal
