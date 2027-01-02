import datetime
import functools
from collections.abc import Callable
from contextlib import AbstractContextManager

from polling import wait_for
from test_driver.machine import BaseMachine

CONTAINER = "container@demo.service"
PROXY = "demo-http-proxy.service"
SOCKET = "demo-http-proxy.socket"
WAIT = datetime.timedelta(minutes=15)
# コンテナと一緒に止まるユニットを待つ長さです。
STOP_WITH = datetime.timedelta(seconds=10)


def wait_for_property(
    machine: BaseMachine,
    unit: str,
    name: str,
    expected: str,
    timeout: datetime.timedelta = WAIT,
) -> None:
    """`unit`のプロパティが`expected`になるまで待ちます。"""
    wait_for(
        lambda: machine.get_unit_property(unit, name),
        lambda value: value == expected,
        timeout,
    )


def connect_command(url: str) -> str:
    """`url`へ繋ぐコマンドです。

    VMのネットワークにはtest driverから入れないので、VMの中の`curl`で繋ぎます。
    """
    return f"curl --fail --silent --max-time 3 '{url}'"


def assert_forwards(machine: BaseMachine, url: str, version: str) -> None:
    """ソケットが待ち受けていて、`version`の定義のコンテナへ中継することを確認します。"""
    state = machine.get_unit_property(SOCKET, "ActiveState")
    assert state == "active", state
    response = machine.wait_until_succeeds(connect_command(url), timeout=30)
    assert response.strip() == version, response


def check_switch(
    machine: BaseMachine,
    subtest: Callable[[str], AbstractContextManager[None]],
    url: str,
    moved_url: str,
    release_file: str,
) -> None:
    """構成を切り替えた時の、コンテナとソケットの動きを確認します。"""
    # 切り替えると`/run/current-system`が変わるので、起動した時の構成から辿ります。
    booted = "/run/booted-system"
    switch = "bin/switch-to-configuration test"

    with subtest("待ち受けだけを変えた構成へ切り替えると、新しい待ち受けになる"):
        machine.succeed(f"{booted}/specialisation/moved/{switch}")
        assert_forwards(machine, moved_url, "old")
        machine.fail(connect_command(url))
        machine.succeed(f"{booted}/{switch}")
        assert_forwards(machine, url, "old")

    with subtest("構成の切り替えが他のユニットの停止を待つ間も、コンテナは動き続ける"):
        running = machine.get_unit_property(CONTAINER, "InvocationID")
        machine.succeed(
            "systemd-run --unit=switch --service-type=oneshot --remain-after-exit --no-block"
            f" {booted}/specialisation/new/{switch}"
        )
        wait_for_property(machine, "slow-stop.service", "ActiveState", "deactivating")
        assert_forwards(machine, url, "old")
        # 止まって起動し直したのではなく、動き続けていることを見ます。
        assert machine.get_unit_property(CONTAINER, "InvocationID") == running

    with subtest("構成の切り替えが終わると、新しい定義で動いている"):
        machine.succeed(f"touch {release_file}")
        machine.wait_for_unit("switch.service")
        assert_forwards(machine, url, "new")


def test(
    machine: BaseMachine,
    subtest: Callable[[str], AbstractContextManager[None]],
    url: str,
    moved_url: str,
    release_file: str,
) -> None:
    """`url`は、ホスト側のsocketへ繋ぐURLです。
    `moved_url`は、待ち受けだけを変えた構成へ切り替えた後のURLです。
    `release_file`は、停止の途中で待っているユニットを先へ進めるファイルです。
    """
    assert_forwards_to = functools.partial(assert_forwards, machine, url)

    def state(unit: str) -> str:
        return machine.get_unit_property(unit, "ActiveState")

    def assert_stays_stopped() -> None:
        """接続が届いても、コンテナが起動しないことを確認します。"""
        wait_for_property(machine, CONTAINER, "ActiveState", "inactive")
        machine.fail(connect_command(url))
        assert state(CONTAINER) == "inactive", state(CONTAINER)

    machine.wait_for_unit("multi-user.target")

    with subtest("コンテナへ中継する"):
        assert_forwards_to("old")

    with subtest("手で止めたコンテナは、接続が届いても止まったままになる"):
        machine.succeed(f"systemctl stop {CONTAINER}")
        assert_stays_stopped()

    with subtest("コンテナを起動すると待ち受けに戻る"):
        machine.succeed(f"systemctl start {CONTAINER}")
        assert_forwards_to("old")

    with subtest("コンテナを再起動しても待ち受けに戻る"):
        machine.succeed(f"systemctl restart {CONTAINER}")
        assert_forwards_to("old")

    # コンテナの中の`poweroff`のように、systemdのジョブを経ずに止まる場合です。
    # proxyが動いていると接続はそちらへ届いて、コンテナを起動する経路を通らないので、先に止めます。
    with subtest("自分で止まったコンテナは、接続が届いても止まったままになる"):
        machine.succeed(f"systemctl stop {PROXY}")
        machine.succeed(f"systemctl kill --signal=TERM {CONTAINER}")
        assert_stays_stopped()
        assert state(SOCKET) == "inactive", state(SOCKET)
        machine.succeed(f"systemctl start {CONTAINER}")
        assert_forwards_to("old")

    # proxyが残ると、待ち受けのファイル記述子を持ったままなのでポートが開いたままになります。
    # コンテナを起動し直した時に、systemdがソケットの起動を拒む原因にもなります。
    with subtest("自分で止まったコンテナと一緒に、動いているproxyも止まる"):
        assert state(PROXY) == "active", state(PROXY)
        machine.succeed(f"systemctl kill --signal=TERM {CONTAINER}")
        for unit in [PROXY, SOCKET]:
            wait_for_property(machine, unit, "ActiveState", "inactive", STOP_WITH)
        assert_stays_stopped()
        machine.succeed(f"systemctl start {CONTAINER}")
        assert_forwards_to("old")

    with subtest("異常終了したコンテナが自動で再起動すると、待ち受けに戻る"):
        machine.succeed(f"systemctl kill --signal=KILL {CONTAINER}")
        wait_for_property(machine, CONTAINER, "NRestarts", "1")
        machine.wait_for_unit(CONTAINER)
        assert_forwards_to("old")

    check_switch(machine, subtest, url, moved_url, release_file)
