from test_driver.machine import BaseMachine


def test(machine: BaseMachine, nft: str, nsenter: str, tables: dict[str, str]) -> None:
    """`tables`は、コンテナの名前から、`nft list table`へ渡すテーブルの指定への対応です。"""
    for name, table in tables.items():
        machine.wait_for_unit(f"container@{name}.service")
        # コンテナの中のコマンドには頼らずに、
        # ホストの`nft`でコンテナのネットワーク名前空間へ入って見ます。
        machine.wait_until_succeeds(
            f'{nsenter} --target="$(machinectl show {name} --property=Leader --value)" --net'
            f" {nft} list table {table}"
        )
