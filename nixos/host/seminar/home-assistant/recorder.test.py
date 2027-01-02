import datetime

import psycopg
from nspawn_postgresql import Owner, connect_as
from polling import wait_for
from psycopg.rows import scalar_row
from test_driver.machine import NspawnMachine


def test(hass: NspawnMachine, owner: Owner) -> None:
    """`owner`は、Home Assistantを動かすユーザのIDです。"""
    # ロールとデータベースを作り終えるまで待ちます。
    hass.wait_for_unit("postgresql-setup.service")

    # Home Assistantと同じユーザとして、同じソケットから同じデータベースを読みます。
    with connect_as(
        hass, owner, host="/run/postgresql", user="hass", dbname="hass"
    ) as connection:
        # 失敗した問い合わせの後も、同じ接続で問い合わせ直せるようにします。
        connection.autocommit = True
        cursor = connection.cursor(row_factory=scalar_row)

        def recorded_states() -> int:
            try:
                count = cursor.execute("SELECT count(*) FROM states").fetchone()
            except psycopg.errors.UndefinedTable:
                # recorderがテーブルを作るまでは、問い合わせが失敗します。
                return 0
            assert isinstance(count, int), count
            return count

        wait_for(
            recorded_states, lambda count: count > 0, datetime.timedelta(seconds=180)
        )
