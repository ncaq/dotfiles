import datetime
import time
from urllib.error import HTTPError
from urllib.request import urlopen

from nspawn_network import network_of
from test_driver.machine import NspawnMachine


def status_of(url: str) -> int:
    try:
        # 宛先はテストが渡すコンテナのアドレスだけです。
        with urlopen(url, timeout=10) as response:  # noqa: S310
            return response.status
    except HTTPError as error:
        return error.code


def wait_status(url: str, timeout: datetime.timedelta) -> int:
    """404以外になるまで待って、最後の結果を返します。"""
    deadline = time.monotonic() + timeout.total_seconds()
    while (status := status_of(url)) == 404 and time.monotonic() < deadline:
        time.sleep(0.5)
    return status


def test(
    hass: NspawnMachine,
    host: NspawnMachine,
    address: str,
    port: int,
    media_keys: list[str],
) -> None:
    hass.start()
    host.wait_for_open_port(port, address, timeout=datetime.timedelta(seconds=120))

    # Home Assistantは統合を読み込む前から待ち受けるので、メディアの入口ができるまで待ちます。
    # 設定の検証に失敗したリカバリモードでは、入口ができずに404のままになります。
    with network_of(host):
        for key in media_keys:
            status = wait_status(
                f"http://[{address}]:{port}/media/{key}/test.mp4",
                datetime.timedelta(seconds=30),
            )
            assert status == 401, (key, status)
