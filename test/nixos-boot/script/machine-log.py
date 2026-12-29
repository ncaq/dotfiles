from test_driver.machine import BaseMachine


def test(machine: BaseMachine, started_units: dict[str, str], wheel_user: str) -> None:
    """`started_units`は、マシンの名前から、それを起動するユニットへの対応です。
    `wheel_user`は、sudo無しで読めることを確かめる`wheel`のユーザです。
    """
    for name, unit in started_units.items():
        # 起動に失敗した時は`wait_for_unit`がその時点で落ちるので、
        # ログが現れるのをタイムアウトまで待ち続けずに済みます。
        machine.wait_for_unit(unit)
        # 中のsystemdのログが、フィールドで絞り込める形で届いていることを見ます。
        # コンソールの1行として届くと`_PID`や`SYSLOG_IDENTIFIER`が残らず、何も出ません。
        # `journalctl`は何も無い時に`-- No entries --`を標準出力へ出すので、`--quiet`で消します。
        machine.wait_until_succeeds(
            f"runuser -u {wheel_user} --"
            f" machine-log {name} --no-pager --quiet --output=cat"
            " _PID=1 SYSLOG_IDENTIFIER=systemd"
            " | grep --quiet ."
        )
