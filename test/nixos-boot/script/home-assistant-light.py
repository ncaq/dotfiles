from test_driver.machine import BaseMachine


def test(machine: BaseMachine, probe: str) -> None:
    # Home Assistantは、状態の式がおかしくてもエラーをログに書くだけで動き続けます。
    # 元のスイッチが利用不可の間に操作した時の警告は、テストの場面によるものなので見ません。
    log = machine.succeed(f"{probe} 2>&1")
    assert "ERROR" not in log, log
