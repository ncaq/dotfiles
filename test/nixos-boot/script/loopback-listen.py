from test_driver.machine import BaseMachine


def test(machine: BaseMachine, listens: list[str]) -> None:
    """`listens`は、待ち受けているはずの`<アドレス>:<ポート>`です。"""
    # `wait_for_open_port`のように繋いで確かめると、
    # 接続が起動の引き金になってテストVMの中でコンテナが起き上がるので、`ss`で見ます。
    for listen in listens:
        machine.wait_until_succeeds(
            f"ss -Hltn | grep --quiet --fixed-strings ' {listen} '"
        )
