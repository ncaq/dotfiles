from test_driver.machine import BaseMachine


def test(machine: BaseMachine, listen_streams: list[str]) -> None:
    """proxyのsocketが、宣言した全てのアドレスで待ち受けていることを見ます。

    `listen_streams`は、全てのproxyのsocketが待ち受けるアドレスとポートです。
    """
    for stream in listen_streams:
        machine.wait_until_succeeds(f"ss -Hltn | grep -qF ' {stream} '")
