from test_driver.machine import BaseMachine


def test(
    machine: BaseMachine,
    all_names: list[str],
    started_units: dict[str, str],
    wheel_user: str | None,
) -> None:
    """マシンの中のjournalが、ホストの`machine-log`で読めることを見ます。

    `all_names`は、起動しないマシンも含めた全てのマシンの名前です。
    `started_units`は、テストVMでも起動するマシンの名前から、そのユニットへの対応です。
    `wheel_user`は、sudo無しで読めることを確かめる`wheel`のユーザです。
    """
    machine_log_list = machine.succeed("machine-log").splitlines()
    assert sorted(machine_log_list) == sorted(all_names), machine_log_list

    for name, unit in started_units.items():
        machine.wait_for_unit(unit)
        machine.wait_until_succeeds(
            f"machine-log {name} --no-pager --quiet --output=cat"
            " _PID=1 SYSLOG_IDENTIFIER=systemd"
            " | grep -q ."
        )
        if wheel_user is not None:
            machine.succeed(
                f"runuser -u {wheel_user} --"
                f" machine-log {name} --no-pager --quiet --output=cat _PID=1"
                " | grep -q ."
            )
