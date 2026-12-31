import datetime
from collections.abc import Callable
from contextlib import AbstractContextManager
from urllib.request import urlopen

from nspawn_network import network_of
from polling import wait_for
from test_driver.machine import NspawnMachine

CONTAINER = "container@demo.service"
PROXY = "demo-proxy.service"


def test(
    machine: NspawnMachine,
    subtest: Callable[[str], AbstractContextManager[None]],
    port: int,
) -> None:
    """`port`は、ホスト側のsocketが待ち受けるポートです。"""
    streams = [f"[::1]:{port}", f"127.0.0.1:{port}"]

    def state(unit: str) -> str:
        return machine.get_unit_property(unit, "ActiveState")

    def assert_relays(stream: str) -> None:
        """接続を1回だけ試して、起動の引き金になった接続がそのまま中継されることを確認します。"""
        with (
            network_of(machine),
            urlopen(f"http://{stream}/", timeout=60) as response,
        ):
            relayed = response.read().decode()
        assert relayed.strip() == "ok", relayed
        assert state(CONTAINER) == "active", state(CONTAINER)

    def wait_until_inactive(unit: str) -> None:
        wait_for(
            lambda: state(unit),
            lambda current: current == "inactive",
            datetime.timedelta(seconds=10),
        )

    machine.wait_for_unit("sockets.target")

    # 接続すると起動の引き金になるので、`ss`で見ます。
    with subtest("両方のloopbackで待ち受けるだけでは、コンテナは起動しない"):
        listening = machine.succeed("ss -Hltn").split()
        for stream in streams:
            assert stream in listening, (stream, listening)
        assert state(CONTAINER) == "inactive", state(CONTAINER)

    for stream in streams:
        with subtest(f"{stream}への最初の接続でコンテナが起動して中継される"):
            assert_relays(stream)
            machine.succeed(f"systemctl stop {CONTAINER}")
            wait_until_inactive(PROXY)

    # コンテナの中の`poweroff`のように、systemdのジョブを経ずに止まる場合です。
    # proxyが残ると、接続はそちらへ届いて、コンテナを起動する経路を通りません。
    with subtest("自分で止まったコンテナが、次の接続で起動する"):
        assert_relays(streams[0])
        assert state(PROXY) == "active", state(PROXY)
        machine.succeed(f"systemctl kill --signal=TERM {CONTAINER}")
        wait_until_inactive(CONTAINER)
        wait_until_inactive(PROXY)
        assert_relays(streams[0])
