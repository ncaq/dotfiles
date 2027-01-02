"""NixOS Testのテストスクリプトから、コンテナの中のPostgreSQLへ繋ぐためのモジュール。

`psql`へSQLを文字列で渡さずに、本番のアプリも使うpsycopgで繋ぐ。
SQLがシェルの引用符を通らず、結果も失敗も型の付いた値として受け取れる。

```python
with connect_as(
    machine, owner, host="/run/postgresql", user="demo", dbname="demo"
) as connection:
    connection.execute("SELECT count(*) FROM item").fetchone()
```
"""

import os
from collections.abc import Generator
from contextlib import contextmanager
from typing import TypedDict

import psycopg
from nspawn_filesystem import path_in
from psycopg.rows import TupleRow
from test_driver.machine import NspawnMachine


class Owner(TypedDict):
    """接続するプロセスのユーザとグループのID。"""

    uid: int
    gid: int


@contextmanager
def _running_as(owner: Owner) -> Generator[None]:
    # グループもrootのままにすると、rootのグループにだけ開いたソケットへ繋がってしまう。
    groups = os.getgroups()
    os.setgroups([])
    os.setegid(owner["gid"])
    os.seteuid(owner["uid"])
    try:
        yield
    finally:
        os.seteuid(0)
        os.setegid(0)
        os.setgroups(groups)


def connect_as(
    machine: NspawnMachine, owner: Owner, *, host: str, user: str, dbname: str
) -> psycopg.Connection[TupleRow]:
    """`machine`の中の`host`のディレクトリにあるソケットへ、`owner`のプロセスとして繋ぐ。

    まだ起動していないマシンは起動して待つ。
    `user`は名乗るロールで、peer認証はこれを`owner`のユーザと照合する。
    カーネルが相手へ伝えるのは繋いだ時点のユーザなので、繋いだ後はrootに戻す。
    """
    # コンテナのファイルを`/proc`から辿れるのはrootだけなので、ユーザを切り替える前に開いておく。
    # 開いた後も、中のソケットへ繋ぐ時に、ディレクトリとソケットの権限は`owner`として確かめられる。
    directory = os.open(path_in(machine, host), os.O_PATH | os.O_DIRECTORY)
    try:
        with _running_as(owner):
            return psycopg.connect(
                host=f"/proc/self/fd/{directory}", user=user, dbname=dbname
            )
    finally:
        os.close(directory)
