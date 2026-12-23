from test_driver.machine import BaseMachine


def test(machine: BaseMachine, ports: list[int]) -> None:
    """`ports`は、Serveの転送先のポートです。"""
    # `wait_for_open_port`はTCP接続で確かめるので使いません。
    # 転送先がsocket activationのproxyだと接続がそのまま起動の引き金になり、
    # テストVMの中でコンテナが起き上がってしまいます。
    for port in ports:
        machine.wait_until_succeeds(
            f"ss -Hltn 'sport = :{port}' | grep -qF '[::1]:{port}'"
        )
