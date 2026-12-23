from collections.abc import Callable
from contextlib import AbstractContextManager

from test_driver.machine import BaseMachine


def test(
    machine: BaseMachine,
    subtest: Callable[[str], AbstractContextManager[None]],
    target_address: str,
    target_port: str,
    check_port: str,
    exec_start: str,
) -> None:
    """`target_address`と`target_port`は、中継先になるコンテナ側のアドレスとポートです。
    `check_port`は、proxyを代わりに待ち受けさせるポートです。
    `exec_start`は、proxyのユニットが動かすコマンドです。
    """
    machine.wait_for_unit("sockets.target")

    # 接続すると起動の引き金になって中のコンテナが起き上がろうとするので、`ss`で見ます。
    with subtest("両方のloopbackで待ち受ける"):
        for stream in [f"[::1]:{target_port}", f"127.0.0.1:{target_port}"]:
            machine.wait_until_succeeds(f"ss -Hltn | grep -qF ' {stream} '")

    # proxyのユニットの`ExecStart`をそのまま動かして見ます。
    # テストのマシンの中でさらにコンテナを起動することはできないので、
    # 転送先のアドレスをloopbackに付けて、そこへ代わりのHTTPサーバを立てます。
    with subtest("転送先へ中継する"):
        machine.succeed(f"ip -6 addr add {target_address}/128 dev lo nodad")
        machine.succeed("mkdir -p /tmp/demo && echo ok > /tmp/demo/index.html")
        machine.succeed(
            "systemd-run --unit=demo-check-target"
            f" python3 -m http.server --bind {target_address} --directory /tmp/demo {target_port}"
        )
        machine.wait_until_succeeds(
            f"curl --fail --silent --max-time 3 'http://[{target_address}]:{target_port}/'"
        )
        machine.succeed(
            "systemd-run --unit=demo-check-proxy"
            f" systemd-socket-activate --listen='[::1]:{check_port}' {exec_start}"
        )
        relayed = machine.wait_until_succeeds(
            f"curl --fail --silent --max-time 3 'http://[::1]:{check_port}/'"
        )
        assert relayed.strip() == "ok", relayed
