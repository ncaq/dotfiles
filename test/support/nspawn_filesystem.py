"""NixOS Testのテストスクリプトから、コンテナのファイルを直に使うためのモジュール。

テストスクリプトはコンテナの外のtest driverで動くので、
そのまま標準ライブラリでファイルを開くと、コンテナの外のファイルを開くことになる。
test driverはコンテナと同じビルドのサンドボックスの中のrootなので、
コンテナのPID 1から見えるファイルを`/proc`から辿れば、
コンテナの中で`cat`などを動かさなくても、中のファイルをそのまま読み書きできる。

```python
assert path_in(machine, "/run/demo/count").read_text() == "1"
```
"""

from pathlib import Path

from test_driver.machine import NspawnMachine


def path_in(machine: NspawnMachine, path: str) -> Path:
    """`machine`の中の絶対パスの`path`を、test driverから開けるパスにする。

    まだ起動していないマシンは起動して待つ。
    `/run`のように、コンテナの中でマウントされたものも中と同じに見える。
    rootとして開くので、コンテナの中のユーザの権限を確かめることには使えない。
    絶対パスを指すシンボリックリンクは、コンテナの外のファイルとして辿られる。
    """
    assert path.startswith("/"), path
    machine.start()
    return Path(f"/proc/{machine.get_systemd_process}/root{path}")
