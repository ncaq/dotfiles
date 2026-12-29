from collections.abc import Callable
from contextlib import AbstractContextManager

from test_driver.machine import BaseMachine

CONTAINER = "container@demo.service"
PROXY = "demo-proxy.service"


def test(
    machine: BaseMachine,
    subtest: Callable[[str], AbstractContextManager[None]],
    port: str,
) -> None:
    """`port`は、ホスト側のsocketが待ち受けるポートです。"""
    streams = [f"[::1]:{port}", f"127.0.0.1:{port}"]

    def state(unit: str) -> str:
        return machine.succeed(
            f"systemctl show --property=ActiveState --value {unit}"
        ).strip()

    def assert_relays(stream: str) -> None:
        """接続を1回だけ試して、起動の引き金になった接続がそのまま中継されることを確認します。"""
        relayed = machine.succeed(
            f"curl --fail --silent --show-error --max-time 60 'http://{stream}/'"
        )
        assert relayed.strip() == "ok", relayed
        assert state(CONTAINER) == "active", state(CONTAINER)

    def wait_until_inactive(unit: str) -> None:
        # test driverは`pipefail`で動かすので、`grep -q`へ繋ぐと、
        # 先に終わった`grep`のせいで`systemctl`がSIGPIPEで失敗することがあります。
        machine.wait_until_succeeds(
            f'[ "$(systemctl show --property=ActiveState --value {unit})" = inactive ]',
            timeout=10,
        )

    machine.wait_for_unit("sockets.target")

    # 接続すると起動の引き金になるので、`ss`で見ます。
    with subtest("両方のloopbackで待ち受けるだけでは、コンテナは起動しない"):
        for stream in streams:
            machine.wait_until_succeeds(f"ss -Hltn | grep -qF ' {stream} '")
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
