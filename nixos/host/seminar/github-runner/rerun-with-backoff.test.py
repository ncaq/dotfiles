import datetime
import itertools
from collections.abc import Callable
from contextlib import AbstractContextManager

from nspawn_filesystem import path_in
from polling import wait_for
from test_driver.machine import NspawnMachine


def test(
    machine: NspawnMachine,
    subtest: Callable[[str], AbstractContextManager[None]],
) -> None:
    starts_file = path_in(machine, "/var/lib/flaky/starts")

    def read_starts() -> list[float]:
        """起動した時刻です。まだ1度も起動していなければ空になります。"""
        if not starts_file.exists():
            return []
        return [float(line) for line in starts_file.read_text().splitlines()]

    machine.wait_for_unit("multi-user.target")
    machine.succeed("systemctl start --no-block flaky.service")
    starts = wait_for(
        read_starts,
        lambda starts: len(starts) >= 5,
        datetime.timedelta(seconds=120),
    )
    intervals = [later - earlier for earlier, later in itertools.pairwise(starts)]

    with subtest("失敗が続くと間隔が伸びる"):
        assert 4 < intervals[0] < 10, intervals
        assert 10 < intervals[1] < 25, intervals

    with subtest("成功で終わるとすぐ起動し直される"):
        # 1秒動いてから成功で終わるので、間隔には動いていた1秒が入ります。
        assert intervals[2] < 4, intervals

    with subtest("成功の後の失敗は最短の間隔から始まる"):
        assert 4 < intervals[3] < 10, intervals

    with subtest("動き続けている間は起動し直されない"):
        machine.succeed("systemctl is-active flaky.service")
        assert read_starts() == starts

    # シャットダウンで止められた時にも`OnSuccess=`は呼ばれます。
    # そこで起動し直すと、ランナのコンテナが止まるのを待つホストの設定の適用が進まなくなります。
    with subtest("シャットダウンは起動し直しに邪魔されずに終わる"):
        machine.shutdown()
