import datetime
import json
import shlex
from typing import Any
from urllib.error import HTTPError
from urllib.parse import urlsplit
from urllib.request import Request, urlopen

from nspawn_network import network_of
from test_driver.machine import NspawnMachine

# 端末のアドレスです。
CLIENT_ADDRESS = "2001:db8::1"


def request_via_cloudflared(origin: str, host_name: str, path: str) -> Request:
    """端末からの要求を、cloudflaredが中継した時の形にします。"""
    # 宛先はテストが渡すコンテナのアドレスだけです。
    return Request(  # noqa: S310
        f"{origin}{path}",
        headers={
            "Host": host_name,
            # Cloudflareは、端末が送ってきた`X-Forwarded-For`を消さずに、
            # 端末のアドレスを後ろに足します。
            # 端末がローカルのアドレスを騙っている状態です。
            "X-Forwarded-For": f"192.168.0.1,{CLIENT_ADDRESS}",
            "X-Forwarded-Proto": "https",
        },
    )


def check_urls(origin: str, host_name: str) -> None:
    """Home Assistantが、端末から見たURLを答えることを見ます。"""
    url = f"https://{host_name}/"

    metadata_request = request_via_cloudflared(
        origin, host_name, "/.well-known/oauth-authorization-server"
    )
    with urlopen(metadata_request, timeout=10) as response:  # noqa: S310
        metadata = json.load(response)
    assert metadata["authorization_endpoint"].startswith(url), metadata

    # MCPのクライアントは、トークンの無い要求への応答からOAuthの入口を辿ります。
    try:
        urlopen(  # noqa: S310
            request_via_cloudflared(origin, host_name, "/api/"), timeout=10
        )
    except HTTPError as error:
        assert error.code == 401, error
        challenge = error.headers["WWW-Authenticate"]
        assert f'resource_metadata="{url}' in challenge, challenge
    else:
        raise AssertionError("トークンの無い要求が受け付けられました")


def test(
    hass: NspawnMachine,
    host: NspawnMachine,
    host_name: str,
    origin: str,
    storage_dir: str,
) -> None:
    """`origin`は、cloudflaredが中継する先です。"""

    def check_after_startup() -> None:
        destination = urlsplit(origin)
        assert destination.hostname is not None
        assert destination.port is not None
        # Home Assistantは、画面と認証の準備が済んでから待ち受けます。
        host.wait_for_open_port(
            destination.port,
            destination.hostname,
            timeout=datetime.timedelta(seconds=120),
        )
        with network_of(host):
            check_urls(origin, host_name)

    def read_storage(key: str) -> dict[str, Any]:
        return json.loads(hass.succeed(f"cat {storage_dir}/{key}"))

    def restart_with_core_config(content: str) -> None:
        """`core.config`を書き換えてから、Home Assistantを起動し直します。

        起動の途中で止めると終わるまで長く待たされるので、待たずに強制終了します。
        止める時に状態を書き込まれずに済み、電源が落ちた後の起動と同じ形にもなります。
        """
        hass.succeed(
            "systemctl kill --signal=KILL home-assistant.service",
            "systemctl stop home-assistant.service",
            f"printf '%s' {shlex.quote(content)} >{storage_dir}/core.config",
            "systemctl reset-failed home-assistant.service",
            "systemctl start home-assistant.service",
        )
        check_after_startup()

    hass.start()
    check_after_startup()

    # 認証に失敗した記録に、Home Assistantが接続元と見なしたアドレスが残ります。
    hass.wait_until_succeeds(
        "journalctl --boot --unit=home-assistant"
        f" --grep='invalid authentication from .*[(]{CLIENT_ADDRESS}[)]'",
        timeout=datetime.timedelta(seconds=30),
    )

    # 宣言したHTTPの設定は、Home Assistantが今の版の形に変換して書き戻します。
    # 形が合わないと、宣言は捨てられて既定の設定に戻ります。
    http_storage = read_storage("http")
    assert http_storage["data"]["stable"]["use_x_forwarded_for"], http_storage

    # 自宅の位置のように画面で設定したものを、起動の時に消してはいけません。
    # 宣言した項目は、画面で変えても元に戻ります。
    core_config = read_storage("core.config")
    core_config["data"] |= {
        "elevation": 123,
        "location_name": "changed",
        "external_url": None,
    }
    restart_with_core_config(json.dumps(core_config))
    data = read_storage("core.config")["data"]
    actual = (data["elevation"], data["location_name"], data["external_url"])
    assert actual == (123, "自宅", f"https://{host_name}"), data

    # ファイルが壊れていても、宣言した項目だけで起動します。
    # 作り直したファイルの形の変換で、宣言した言語が英語に戻ってもいけません。
    for broken in ["{", ""]:
        restart_with_core_config(broken)
        data = read_storage("core.config")["data"]
        assert data["language"] == "ja", data
