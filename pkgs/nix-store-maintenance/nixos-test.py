import datetime
from collections.abc import Callable
from contextlib import AbstractContextManager

from test_driver.machine import BaseMachine


def test(
    machine: BaseMachine,
    subtest: Callable[[str], AbstractContextManager[None]],
    retry_unit: str,
    retry_attempts_file: str,
    main_failure_unit: str,
    main_failure_attempts_file: str,
    max_attempts: int,
) -> None:
    """起動の流れと、再試行の打ち切りを見ます。

    `retry_unit`は前処理が必ず失敗するサービスで、
    `main_failure_unit`は前処理は成功して本体が失敗するサービスです。
    それぞれの`attempts_file`は、前処理が動くたびに1行ずつ書き足されるファイルです。
    """

    def unit_property(unit: str, name: str) -> str:
        return machine.succeed(
            f"systemctl show --property={name} --value {unit}"
        ).strip()

    def wait_until_stopped(unit: str) -> None:
        # 起動し直す合間は`activating`なので、止まったままになるのは終わった時だけです。
        # 失敗で止まった時も待ち終えて、後の検査で分かりやすく落とします。
        machine.wait_until_succeeds(
            f"systemctl show --property=ActiveState --value {unit}"
            " | grep --line-regexp --extended-regexp 'inactive|failed'",
            timeout=datetime.timedelta(seconds=60),
        )
        # 再試行が止まっていなければ、この後も起動し直して回数が増えます。
        machine.sleep(duration=datetime.timedelta(seconds=3))

    def attempts(attempts_file: str) -> int:
        return int(machine.succeed(f"wc --lines < {attempts_file}").strip())

    machine.wait_for_unit("multi-user.target")

    with subtest("起動の流れ"):
        machine.succeed("systemctl is-active nix-gc-after-boot.timer")
        # タイマーが起動する相手。systemdが読み取った後の値で見ます。
        after_boot_unit = unit_property("nix-gc-after-boot.timer", "Unit")
        assert after_boot_unit == "nix-gc.timer", after_boot_unit

        # 本体の失敗とタイムアウトを再試行から外す指定。
        # systemdが読み取った後の値で見ます。シグナルは`SIG`を除いた名前で返ります。
        gc_restart_prevent = unit_property(
            "nix-gc.service", "RestartPreventExitStatus"
        ).split()
        for expected in ["1", "255", "TERM", "KILL"]:
            assert expected in gc_restart_prevent, (expected, gc_restart_prevent)

    with subtest("再試行の打ち切り"):
        machine.succeed(f"systemctl start --no-block {retry_unit}")
        wait_until_stopped(retry_unit)
        retry_attempts = attempts(retry_attempts_file)
        assert retry_attempts == max_attempts, retry_attempts
        # 失敗で終わった時は`failed`になります。
        retry_state = unit_property(retry_unit, "ActiveState")
        assert retry_state == "inactive", retry_state

    with subtest("本体の失敗は再試行しない"):
        machine.succeed(f"systemctl start --no-block {main_failure_unit}")
        wait_until_stopped(main_failure_unit)
        main_failure_attempts = attempts(main_failure_attempts_file)
        assert main_failure_attempts == 1, main_failure_attempts
        main_failure_state = unit_property(main_failure_unit, "ActiveState")
        assert main_failure_state == "failed", main_failure_state
        main_failure_restarts = unit_property(main_failure_unit, "NRestarts")
        assert main_failure_restarts == "0", main_failure_restarts
