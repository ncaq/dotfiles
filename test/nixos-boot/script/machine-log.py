from test_driver.machine import BaseMachine


def test(
    machine: BaseMachine,
    all_names: list[str],
    started_units: dict[str, str],
    wheel_user: str | None,
) -> None:
    """`all_names`は、起動しないマシンも含めた全てのマシンの名前です。
    `started_units`は、テストVMでも起動するマシンの名前から、そのユニットへの対応です。
    `wheel_user`は、sudo無しで読めることを確かめる`wheel`のユーザです。
    """
    # 引数無しの一覧で、このホストのマシンがコマンドへ渡っていることを確かめます。
    # コマンド自体の分岐は、パッケージのテスト(`pkgs/machine-log`)で見ています。
    machine_log_list = machine.succeed("machine-log").splitlines()
    assert sorted(machine_log_list) == sorted(all_names), machine_log_list

    for name, unit in started_units.items():
        # 他のトピックがマシンの起動を待った後に走ることには頼らず、ここで待ちます。
        # 起動に失敗した時は`wait_for_unit`がその時点で落ちるので、
        # ログが現れるのをタイムアウトまで待ち続けずに済みます。
        machine.wait_for_unit(unit)
        # 中のsystemdのログが、フィールドで絞り込める形で届いていることを見ます。
        # コンソールの1行として届くと`_PID`や`SYSLOG_IDENTIFIER`が残らず、何も出ません。
        # `journalctl`は何も無い時に`-- No entries --`を標準出力へ出すので、`--quiet`で消します。
        machine.wait_until_succeeds(
            f"machine-log {name} --no-pager --quiet --output=cat"
            " _PID=1 SYSLOG_IDENTIFIER=systemd"
            " | grep -q ."
        )
        # マシンごとのディレクトリのACLと、受け手が作るファイルへの引き継ぎが崩れても、
        # 評価とブートは通ったまま、黙って読めなくなります。
        if wheel_user is not None:
            machine.succeed(
                f"runuser -u {wheel_user} --"
                f" machine-log {name} --no-pager --quiet --output=cat _PID=1"
                " | grep -q ."
            )
