from test_driver.machine import BaseMachine


def test(machine: BaseMachine, ports: list[int]) -> None:
    """Serveの転送先が、ホストのIPv6のloopbackで待ち受けていることを見ます。

    `ports`は、Serveの転送先のポートです。
    """
    for port in ports:
        machine.wait_until_succeeds(
            f"ss -Hltn 'sport = :{port}' | grep -qF '[::1]:{port}'"
        )
