import datetime
import http.client
import json

from nspawn_network import network_of
from polling import wait_for
from test_driver.machine import NspawnMachine

UNIT = "garage.service"
# 上流が、開いたままの接続を待つ長さ。
UPSTREAM_DEADLINE = datetime.timedelta(seconds=10)
# 待機中の接続が閉じられるのを待つ長さ。上流の待つ長さより短くする。
CLOSE_TIMEOUT = UPSTREAM_DEADLINE / 2


def test(
    machine: NspawnMachine, s3_port: int, admin_port: int, admin_token: str
) -> None:
    machine.wait_for_unit(UNIT)
    for port in (s3_port, admin_port):
        machine.wait_for_open_port(port, "::1")

    def connect(port: int) -> http.client.HTTPConnection:
        connection = http.client.HTTPConnection(
            "::1", port, timeout=CLOSE_TIMEOUT.total_seconds()
        )
        connection.connect()
        return connection

    def state() -> str:
        return machine.get_unit_property(UNIT, "ActiveState")

    with network_of(machine):
        idle = {port: connect(port) for port in (s3_port, admin_port)}
        busy = connect(admin_port)

    # CaddyやcloudflaredがGarageへの接続を使い回すのと同じく、1度使ってから開いたままにする。
    for port, connection in idle.items():
        connection.request("GET", "/")
        connection.getresponse().read()
        assert connection.sock is not None, f"{port}番が応答の後に接続を閉じました"

    # 本文を途中まで送って、要求を処理中のままにする。
    path = "/v2/UpdateClusterLayout"
    body = json.dumps({"roles": []}).encode()
    busy.putrequest("POST", path)
    busy.putheader("Authorization", f"Bearer {admin_token}")
    busy.putheader("Content-Length", str(len(body)))
    busy.endheaders(body[:1])
    wait_for(
        lambda: machine.succeed(f"journalctl --unit={UNIT} --output=cat"),
        lambda journal: f"POST {path}" in journal,
        datetime.timedelta(minutes=1),
    )

    machine.succeed(f"systemctl stop --no-block {UNIT}")
    for port, connection in idle.items():
        assert connection.sock is not None
        try:
            received = connection.sock.recv(1)
        except TimeoutError as error:
            raise AssertionError(f"{port}番の待機中の接続が閉じられません") from error
        assert received == b"", (port, received)

    # 処理中の要求があるので、まだ止まり終わっていない。
    assert state() == "deactivating", state()
    busy.send(body[1:])
    response = busy.getresponse()
    assert response.status == 200, (response.status, response.read())
    response.read()
    wait_for(state, lambda value: value == "inactive", CLOSE_TIMEOUT)
