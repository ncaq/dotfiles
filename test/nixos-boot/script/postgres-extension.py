from test_driver.machine import BaseMachine


def test(machine: BaseMachine, psql: str, extensions: dict[str, list[str]]) -> None:
    """宣言した拡張が実際に作られることを見ます。

    `extensions`は、データベースの名前から、そこへ作る拡張の名前のリストへの対応です。
    """
    machine.wait_for_unit("postgresql-ready.service")
    for database, names in extensions.items():
        for name in names:
            # `S608`は文字列で組み立てたSQLを警告する。
            # 拡張の名前は実機の構成に宣言したもので、外から来る入力を含まない。
            machine.wait_until_succeeds(
                "nixos-container run postgresql -- runuser -u postgres --"  # noqa: S608
                f" {psql} -h /run/postgresql -d '{database}'"
                f" -tAc \"SELECT 1 FROM pg_extension WHERE extname='{name}'\""
                " | grep -q 1"
            )
