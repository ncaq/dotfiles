import itertools
from collections.abc import Callable
from contextlib import AbstractContextManager

from test_driver.machine import BaseMachine

LIST_EXTENSIONS = "SELECT extname FROM pg_extension"
EXPLAIN_QUERY = "EXPLAIN ANALYZE SELECT sum(i) FROM generate_series(1, 1000) AS i"


def as_user(user: str) -> str:
    # テストのマシンはNixのビルドの中で動いていて、`runuser`の使うPAMが動きません。
    # 断られた理由を文字列で比べるので、メッセージを翻訳させません。
    return f"env LC_ALL=C setpriv --reuid={user} --regid={user} --init-groups"


def test(
    machine: BaseMachine,
    subtest: Callable[[str], AbstractContextManager[None]],
    socket_dirs: dict[str, str],
    extensions: dict[str, list[str]],
) -> None:
    """`socket_dirs`は、クライアントのユーザから、自分専用の中継のソケットの置き場所への対応です。
    `extensions`は、データベースの名前から、そこへ作る拡張の名前のリストへの対応です。
    """
    # ロールとデータベースと拡張を作り終えるまで待ちます。
    machine.wait_for_unit("postgresql-setup.service")

    with subtest("自分のソケットから、自分のユーザとして自分のデータベースへ繋がる"):
        for client, socket_dir in socket_dirs.items():
            user = machine.succeed(
                f"{as_user(client)} psql -h {socket_dir} -d {client}"
                " -tAc 'SELECT current_user'"
            ).strip()
            assert user == client, (client, user)

    # 繋がらないこと自体はソケットの不備でも起きるので、断られた理由まで見ます。
    with subtest("自分のソケットから、他のユーザを名乗れない"):
        for client, socket_dir in socket_dirs.items():
            output = machine.fail(
                f"{as_user(client)} psql -h {socket_dir} -U postgres -d postgres"
                " -tAc 'SELECT 1' 2>&1"
            )
            assert 'Peer authentication failed for user "postgres"' in output, output

    with subtest("他のクライアントのソケットには繋がれない"):
        for client, other in itertools.permutations(socket_dirs, 2):
            output = machine.fail(
                f"{as_user(client)} psql -h {socket_dirs[other]} -d {other}"
                " -tAc 'SELECT 1' 2>&1"
            )
            assert "Permission denied" in output, output

    with subtest("宣言した拡張が作られている"):
        for database, names in extensions.items():
            installed = machine.succeed(
                f"{as_user('postgres')} psql -d {database} -tAc '{LIST_EXTENSIONS}'"
            ).split()
            missing = set(names) - set(installed)
            assert not missing, (database, missing, installed)

    # 設定の値だけでは、ライブラリが無い時やサービスのサンドボックスが止める時に気付けないので、
    # 閾値を下げて実際にコンパイルさせます。
    with subtest("JITコンパイラが動く"):
        plan = machine.succeed(
            f"{as_user('postgres')} psql -d postgres -tA"
            f" -c 'SET jit_above_cost = 0' -c '{EXPLAIN_QUERY}'"
        )
        assert "JIT:" in plan, plan
