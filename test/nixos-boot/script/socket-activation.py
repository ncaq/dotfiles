from test_driver.machine import BaseMachine


def test(machine: BaseMachine, listen_streams: list[str]) -> None:
    """`listen_streams`は、全てのproxyのsocketが待ち受けるアドレスとポートです。"""
    # 他のユニットとポートが衝突すると、評価は通ったまま待ち受けだけが失敗します。
    # 接続すると起動の引き金になってテストVMの中でコンテナが起き上がるので、`ss`で見ます。
    for stream in listen_streams:
        machine.wait_until_succeeds(f"ss -Hltn | grep -qF ' {stream} '")
