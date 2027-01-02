import itertools
from collections.abc import Callable
from contextlib import AbstractContextManager, ExitStack
from typing import TypedDict

import psycopg
from nspawn_postgresql import Owner, connect_as
from psycopg import sql
from psycopg.rows import scalar_row
from test_driver.machine import NspawnMachine


class Limit(TypedDict):
    """`postgresLimit`で宣言した、クライアントの上限。"""

    connection: int
    setting: dict[str, str]


def connection_error(
    machine: NspawnMachine, owner: Owner, *, host: str, user: str, dbname: str
) -> str:
    """接続を断られた理由を返します。"""
    try:
        connect_as(machine, owner, host=host, user=user, dbname=dbname).close()
    except psycopg.OperationalError as error:
        return str(error)
    raise AssertionError(f"{owner}が{host}から{user}として{dbname}へ繋がりました")


def test(
    machine: NspawnMachine,
    subtest: Callable[[str], AbstractContextManager[None]],
    owners: dict[str, Owner],
    socket_dirs: dict[str, str],
    server_socket_dir: str,
    extensions: dict[str, list[str]],
    limits: dict[str, Limit],
) -> None:
    """`owners`は、クライアントと`postgres`のユーザから、そのIDへの対応です。
    `socket_dirs`は、クライアントのユーザから、自分専用の中継のソケットの置き場所への対応です。
    `server_socket_dir`は、PostgreSQL自身のソケットの置き場所です。
    `extensions`は、データベースの名前から、そこへ作る拡張の名前のリストへの対応です。
    `limits`は、クライアントのユーザから、そのクライアントの上限への対応です。
    """
    # ロールとデータベースと拡張を作り終えるまで待ちます。
    machine.wait_for_unit("postgresql-setup.service")

    with subtest("自分のソケットから、自分のユーザとして自分のデータベースへ繋がる"):
        for client, socket_dir in socket_dirs.items():
            with connect_as(
                machine, owners[client], host=socket_dir, user=client, dbname=client
            ) as connection:
                row = connection.execute(
                    "SELECT current_user, current_database()"
                ).fetchone()
            assert row == (client, client), (client, row)

    # 繋がらないこと自体はソケットの不備でも起きるので、断られた理由まで見ます。
    with subtest("自分のソケットから、他のユーザを名乗れない"):
        for client, socket_dir in socket_dirs.items():
            error = connection_error(
                machine,
                owners[client],
                host=socket_dir,
                user="postgres",
                dbname="postgres",
            )
            assert 'Peer authentication failed for user "postgres"' in error, error

    with subtest("他のクライアントのソケットには繋がれない"):
        for client, other in itertools.permutations(socket_dirs, 2):
            error = connection_error(
                machine,
                owners[client],
                host=socket_dirs[other],
                user=other,
                dbname=other,
            )
            assert "Permission denied" in error, error

    with subtest("宣言した拡張が作られている"):
        for database, names in extensions.items():
            with connect_as(
                machine,
                owners["postgres"],
                host=server_socket_dir,
                user="postgres",
                dbname=database,
            ) as connection:
                installed = (
                    connection.cursor(row_factory=scalar_row)
                    .execute("SELECT extname FROM pg_extension")
                    .fetchall()
                )
            missing = set(names) - set(installed)
            assert not missing, (database, missing, installed)

    # 宣言を消して適用し直した状態を、宣言の無いクライアントへ直接付けた上限で再現します。
    with subtest("宣言の無い上限は、適用し直すと消える"):
        unlimited = socket_dirs.keys() - limits.keys()
        assert unlimited, "上限を宣言していないクライアントがありません"
        with connect_as(
            machine,
            owners["postgres"],
            host=server_socket_dir,
            user="postgres",
            dbname="postgres",
        ) as connection:
            for client in unlimited:
                role = sql.Identifier(client)
                connection.execute(
                    sql.SQL("ALTER ROLE {} CONNECTION LIMIT 1").format(role)
                )
                connection.execute(
                    sql.SQL("ALTER ROLE {} SET statement_timeout = '1min'").format(role)
                )
        machine.succeed("systemctl restart postgresql-setup.service")
        with connect_as(
            machine,
            owners["postgres"],
            host=server_socket_dir,
            user="postgres",
            dbname="postgres",
        ) as connection:
            remaining = connection.execute(
                "SELECT rolname, rolconnlimit, rolconfig FROM pg_roles"
                " WHERE rolname = ANY(%s)"
                " AND (rolconnlimit <> -1 OR rolconfig IS NOT NULL)",
                [list(unlimited)],
            ).fetchall()
        assert not remaining, remaining

    with subtest("上限まで繋いでも、他のクライアントは繋がる"):
        for client, limit in limits.items():
            with ExitStack() as stack:
                connections = [
                    stack.enter_context(
                        connect_as(
                            machine,
                            owners[client],
                            host=socket_dirs[client],
                            user=client,
                            dbname=client,
                        )
                    )
                    for _ in range(limit["connection"])
                ]
                error = connection_error(
                    machine,
                    owners[client],
                    host=socket_dirs[client],
                    user=client,
                    dbname=client,
                )
                assert f'too many connections for role "{client}"' in error, error
                for other in socket_dirs.keys() - {client}:
                    connect_as(
                        machine,
                        owners[other],
                        host=socket_dirs[other],
                        user=other,
                        dbname=other,
                    ).close()
                setting = {
                    name: connections[0]
                    .cursor(row_factory=scalar_row)
                    .execute("SELECT current_setting(%s)", [name])
                    .fetchone()
                    for name in limit["setting"]
                }
            assert setting == limit["setting"], (client, setting)

    # 設定の値だけでは、ライブラリが無い時やサービスのサンドボックスが止める時に気付けないので、
    # 閾値を下げて実際にコンパイルさせます。
    with subtest("JITコンパイラが動く"):
        with connect_as(
            machine,
            owners["postgres"],
            host=server_socket_dir,
            user="postgres",
            dbname="postgres",
        ) as connection:
            connection.execute("SET jit_above_cost = 0")
            plans = (
                connection.cursor(row_factory=scalar_row)
                .execute(
                    "EXPLAIN (ANALYZE, FORMAT JSON)"
                    " SELECT sum(i) FROM generate_series(1, 1000) AS i"
                )
                .fetchone()
            )
        # 1つの文の計画が、1要素のリストで返ります。`JIT`は実際にコンパイルした時だけ入ります。
        assert plans is not None
        assert "JIT" in plans[0], plans
