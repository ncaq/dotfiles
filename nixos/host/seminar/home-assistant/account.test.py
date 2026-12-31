import datetime
import json
import time
from pathlib import Path
from typing import Any
from urllib.error import HTTPError
from urllib.parse import urlencode
from urllib.request import Request, urlopen

from nspawn_filesystem import path_in
from nspawn_network import network_of
from test_driver.machine import NspawnMachine


def post(url: str, content_type: str, body: str) -> dict[str, Any]:
    # 宛先はテストが渡すコンテナのアドレスだけです。
    request = Request(  # noqa: S310
        url, data=body.encode(), headers={"Content-Type": content_type}
    )
    with urlopen(request, timeout=10) as response:  # noqa: S310
        return json.load(response)


def post_json(url: str, body: dict[str, Any]) -> dict[str, Any]:
    return post(url, "application/json", json.dumps(body))


def can_create_admin(origin: str, client_id: str) -> bool:
    """初期設定の画面のように、認証無しで最初の管理者を作れるかを返します。"""
    try:
        post_json(
            f"{origin}/api/onboarding/users",
            {
                "name": "a",
                "username": "a",
                "password": "a",
                "client_id": client_id,
                "language": "en",
            },
        )
    except HTTPError as error:
        # 初期設定が済んでいると、入口ごと無くなります。
        if error.code != 404:
            raise
        return False
    return True


def can_login(origin: str, client_id: str, username: str, password: str) -> bool:
    """ログインの画面と同じ手順で、トークンを受け取れるかを返します。"""
    flow = post_json(
        f"{origin}/auth/login_flow",
        {
            "client_id": client_id,
            "redirect_uri": client_id,
            "handler": ["homeassistant", None],
        },
    )
    result = post_json(
        f"{origin}/auth/login_flow/{flow['flow_id']}",
        {"client_id": client_id, "username": username, "password": password},
    )
    if result["type"] != "create_entry":
        # 他の理由で失敗したものを、断られたことにしません。
        assert result["errors"] == {"base": "invalid_auth"}, result
        return False
    token = post(
        f"{origin}/auth/token",
        "application/x-www-form-urlencoded",
        urlencode(
            {
                "grant_type": "authorization_code",
                "client_id": client_id,
                "code": result["result"],
            }
        ),
    )
    return "access_token" in token


def test(
    hass: NspawnMachine,
    host: NspawnMachine,
    address: str,
    port: int,
    accounts: dict[str, str],
    account_file: str,
    storage_dir: str,
    client_id: str,
    password: str,
) -> None:
    """`accounts`は、ユーザ名から、そのアカウントを書いたファイルへの対応です。
    パスワードはどれも`password`です。
    """
    origin = f"http://[{address}]:{port}"

    def wait_ready() -> None:
        # Home Assistantは、画面と認証の準備が済んでから待ち受けます。
        host.wait_for_open_port(port, address, timeout=datetime.timedelta(seconds=120))

    def login(username: str, password: str) -> bool:
        with network_of(host):
            return can_login(origin, client_id, username, password)

    def declare(username: str) -> None:
        """アカウントを宣言して、Home Assistantを起動し直します。"""
        hass.succeed(
            f"install --mode=0400 --owner=hass --group=hass {accounts[username]} {account_file}",
            "systemctl restart home-assistant.service",
        )
        wait_ready()

    hass.start()
    wait_ready()

    # アカウントも利用者も無い状態で、認証無しで最初の管理者を作ろうとします。
    with network_of(host):
        assert not can_create_admin(origin, client_id)
    assert not login("a", "a")

    declare("declared")
    assert not login("declared", "wrong")
    assert login("declared", password)
    # 状態のファイルへは少し遅れて書き込まれます。
    auth_storage = path_in(hass, f"{storage_dir}/auth")
    deadline = time.monotonic() + 30
    while not (auth_storage.exists() and "declared" in auth_storage.read_text()):
        assert time.monotonic() < deadline, "アカウントが状態のファイルに書かれません"
        time.sleep(1)
    users = json.loads(auth_storage.read_text())["data"]["users"]
    people = [(u["name"], u["is_owner"]) for u in users if not u["system_generated"]]
    assert people == [("declared", True)], people

    # 画面で足したアカウントは、起動し直しても残ります。
    provider_storage = path_in(hass, f"{storage_dir}/auth_provider.homeassistant")
    hass.succeed("systemctl stop home-assistant.service")
    provider = json.loads(provider_storage.read_text())
    provider["data"]["users"].append(json.loads(Path(accounts["other"]).read_text()))
    provider_storage.write_text(json.dumps(provider))
    hass.succeed("systemctl start home-assistant.service")
    wait_ready()
    assert login("declared", password)
    assert login("other", password)

    # 利用者が居る時に違うユーザ名を宣言しても、入口は増えません。
    # 増えると、ワンタイムパスワードの無い管理者が新しく作られます。
    declare("renamed")
    assert not login("renamed", password)
    assert login("declared", password)
