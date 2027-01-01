import datetime

from polling import wait_for
from test_driver.machine import NspawnMachine

# Home Assistantと同じユーザとして、同じソケットから同じデータベースを読みます。
# テストのマシンはNixのビルドの中で動いていて、`runuser`の使うPAMが動きません。
PSQL = "setpriv --reuid=hass --regid=hass --init-groups psql -h /run/postgresql -d hass"
COUNT_STATES = "SELECT count(*) FROM states"


def test(hass: NspawnMachine) -> None:
    def recorded_states() -> int:
        # recorderがテーブルを作るまでは、問い合わせが失敗します。
        status, output = hass.execute(f"{PSQL} -tAc '{COUNT_STATES}'")
        return int(output) if status == 0 else 0

    hass.start()
    wait_for(recorded_states, lambda count: count > 0, datetime.timedelta(seconds=180))
