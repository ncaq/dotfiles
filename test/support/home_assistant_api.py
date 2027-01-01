"""NixOS Testのテストスクリプトから、Home AssistantのHTTPのAPIを使うためのモジュール。"""

import json
from typing import Any
from urllib.parse import urlencode
from urllib.request import Request, urlopen


def post(
    url: str, content_type: str, body: str, token: str | None = None
) -> dict[str, Any]:
    """POSTして、応答のJSONを返す。`token`は`login`が返すアクセストークンである。"""
    headers = {"Content-Type": content_type}
    if token is not None:
        headers["Authorization"] = f"Bearer {token}"
    # 宛先はテストが渡すコンテナのアドレスだけである。
    request = Request(url, data=body.encode(), headers=headers)  # noqa: S310
    with urlopen(request, timeout=10) as response:  # noqa: S310
        return json.load(response)


def post_json(
    url: str, body: dict[str, Any], token: str | None = None
) -> dict[str, Any]:
    return post(url, "application/json", json.dumps(body), token)


def login(origin: str, client_id: str, username: str, password: str) -> str | None:
    """ログインの画面と同じ手順で、アクセストークンを受け取る。断られたら`None`を返す。"""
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
        # 他の理由で失敗したものを、断られたことにしない。
        assert result["errors"] == {"base": "invalid_auth"}, result
        return None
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
    return token["access_token"]
