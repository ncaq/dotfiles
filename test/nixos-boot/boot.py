from test_driver.machine import BaseMachine


def test(machine: BaseMachine) -> None:
    # テスト環境はネットワークに繋がっていないため、
    # ネットワーク依存のユニットは失敗します。
    # よって全体成功を期待することはできません。
    # multi-user.targetに到達すればひとまず成功とみなしています。
    machine.wait_for_unit("multi-user.target")
