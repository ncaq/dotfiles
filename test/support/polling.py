"""NixOS Testのテストスクリプトから、条件が成り立つまで待つためのモジュール。

test driverの`wait_until_succeeds`は、コマンドの成否でしか待てない。
Pythonで読んだ値を見て待つ時に使う。

```python
wait_for(
    lambda: machine.get_unit_property("demo.service", "ActiveState"),
    lambda state: state == "inactive",
    datetime.timedelta(seconds=10),
)
```
"""

import datetime
import time
from collections.abc import Callable
from typing import Final

# 確かめ直すまでの秒数。
# すぐに成り立つものは待たせず、長くかかるものは何度も読まないように、倍に増やしていく。
# 増やし続けると、成り立った後も次に確かめるまで待たせてしまうので、頭打ちにする。
FIRST_INTERVAL: Final = 0.1
MAX_INTERVAL: Final = 2.0


def wait_for[T](
    read: Callable[[], T], is_ready: Callable[[T], bool], timeout: datetime.timedelta
) -> T:
    """`read`の値が`is_ready`を満たすまで待って、その値を返す。

    時間切れになったら、最後に読んだ値を添えて失敗する。
    """
    deadline = time.monotonic() + timeout.total_seconds()
    interval = FIRST_INTERVAL
    while not is_ready(value := read()):
        remaining = deadline - time.monotonic()
        assert remaining > 0, f"{timeout}待っても条件が成り立ちません:\n{value}"
        # 期限を越えて眠らずに、期限の時点でもう1度確かめる。
        time.sleep(min(interval, remaining))
        interval = min(interval * 2, MAX_INTERVAL)
    return value
