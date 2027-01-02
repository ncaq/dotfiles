from test_driver.machine import BaseMachine


def test(machine: BaseMachine, guest_members: dict[str, list[str]]) -> None:
    """`guest_members`は、構成をホストの外に持つコンテナの名前から、
    ソケットへグループの権限で繋がる中のユーザの名前のリストへの対応です。
    """
    machine.wait_for_unit("postgresql-ready.service")

    for name, members in guest_members.items():
        machine.wait_for_unit(f"container@{name}.service")
        for member in members:
            # 中のsystemdは渡した`PATH`ではなく自分の既定の場所から実行ファイルを探すので、
            # 絶対パスで書きます。
            row = machine.succeed(
                f"systemd-run --machine={name} --uid={member} --pipe --wait --quiet --collect --"
                " /run/current-system/sw/bin/psql --no-align --tuples-only"
                " --command='SELECT current_user, current_database()'"
            ).strip()
            assert row == f"{name}|{name}", (name, member, row)
