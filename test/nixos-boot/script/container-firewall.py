from test_driver.machine import BaseMachine


def test(machine: BaseMachine, nft: str, nsenter: str, tables: dict[str, str]) -> None:
    """コンテナの中でfirewallのルールセットが読み込まれていることを見ます。

    `tables`は、コンテナの名前から、`nft list table`へ渡すテーブルの指定への対応です。
    """
    for name, table in tables.items():
        machine.wait_for_unit(f"container@{name}.service")
        machine.wait_until_succeeds(
            f'{nsenter} --target="$(machinectl show {name} --property=Leader --value)" --net'
            f" {nft} list table {table}"
        )
