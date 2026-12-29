from test_driver.machine import BaseMachine


def test(
    machine: BaseMachine,
    host_tables: list[str],
    container_tables: dict[str, list[str]],
) -> None:
    """`host_tables`と、コンテナの名前ごとの`container_tables`は、
    `nft list tables`が出すはずの行です。
    """

    def expect_loaded(where: str, enter: str, tables: list[str]) -> None:
        assert tables, f"{where}に宣言されたテーブルがありません"
        loaded = machine.succeed(f"{enter} nft list tables").splitlines()
        missing = set(tables) - set(loaded)
        assert not missing, (where, missing, loaded)

    machine.wait_for_unit("nftables.service")
    expect_loaded("host", "", host_tables)

    for name, tables in container_tables.items():
        machine.wait_for_unit(f"container@{name}.service")
        # コンテナの中のコマンドには頼らずに、
        # ホストの`nft`でコンテナのネットワーク名前空間へ入って見ます。
        leader = machine.succeed(
            f"machinectl show {name} --property=Leader --value"
        ).strip()
        expect_loaded(name, f"nsenter --target={leader} --net", tables)
