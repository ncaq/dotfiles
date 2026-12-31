"""NixOS Testのテストスクリプトから、コンテナのネットワークを直に使うためのモジュール。

テストスクリプトはコンテナの外のtest driverで動くので、
そのまま標準ライブラリで通信すると、コンテナの外から繋ぐことになる。
test driverはコンテナと同じビルドのサンドボックスの中のrootなので、
コンテナのネットワーク名前空間に入れば、
コンテナの中で動かすプログラムを別に用意しなくても、コンテナの中から繋いだのと同じになる。

```python
with network_of(machine):
    assert can_connect("::1", 443)
```
"""

import errno
import os
import socket
from collections.abc import Generator
from contextlib import contextmanager
from pathlib import Path

from test_driver.machine import NspawnMachine


@contextmanager
def network_of(machine: NspawnMachine, uid: int = 0) -> Generator[None]:
    """`with`の中で作ったソケットを、`machine`の中の`uid`のユーザのものにする。

    まだ起動していないマシンは起動して待つ。
    切り替わるのはネットワークとユーザだけで、
    ファイルや`/etc/hosts`はtest driverの側のものが見える。
    """
    machine.start()
    with (
        # 開いておかないと、入った後に元の名前空間を指せなくなる。
        Path("/proc/thread-self/ns/net").open("rb") as outside,
        Path(f"/proc/{machine.get_systemd_process}/ns/net").open("rb") as inside,
    ):
        os.setns(inside.fileno(), os.CLONE_NEWNET)
        os.seteuid(uid)
        try:
            yield
        finally:
            os.seteuid(0)
            os.setns(outside.fileno(), os.CLONE_NEWNET)


def can_connect(address: str, port: int, source: str | None = None) -> bool:
    """TCPで繋がるかを返す。

    ファイアウォールに落とされた接続は応答が無いので、時間切れになった時だけ繋がらなかったとする。
    待ち受けが無くて拒否された時は、ファイアウォールを通っているので例外にする。
    """
    source_address = None if source is None else (source, 0)
    try:
        socket.create_connection(
            (address, port), timeout=1, source_address=source_address
        ).close()
    except TimeoutError:
        return False
    return True


def is_refused(address: str, port: int) -> bool:
    """TCPの接続を、時間切れを待たずにすぐ拒否されるかを返す。

    拒否するのは、待ち受けが無い時のカーネルか、黙って落とさずに拒否するファイアウォールである。
    繋がった時も時間切れになった時も、拒否されなかったとする。
    """
    try:
        can_connect(address, port)
    except ConnectionRefusedError:
        return True
    return False


def send_udp(address: str, port: int, source: tuple[str, int] | None = None) -> str:
    """UDPを1つ送って、送れたら`sent`を、失敗したらerrnoの名前を返す。

    outputのフックで落ちたUDPは送信が`EPERM`で失敗するので、
    届く相手が居なくても見分けられる。
    """
    # `fe80::1%eth0`のような、インタフェースを付けた宛先も読む。
    family, _, _, _, destination = socket.getaddrinfo(
        address, port, type=socket.SOCK_DGRAM
    )[0]
    with socket.socket(family, socket.SOCK_DGRAM) as sock:
        sock.setsockopt(socket.SOL_SOCKET, socket.SO_BROADCAST, 1)
        if source is not None:
            sock.bind(source)
        try:
            sock.sendto(b"probe", destination)
        except OSError as error:
            return errno.errorcode.get(error.errno or 0, str(error.errno))
        return "sent"
