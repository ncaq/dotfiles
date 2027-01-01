import copy
import datetime
import json
from typing import Any
from urllib.request import urlopen

from home_assistant_api import login, post_json
from nspawn_filesystem import path_in
from nspawn_network import network_of
from polling import wait_for
from test_driver.machine import NspawnMachine

DOMAIN = "openai_tts"
ENTITY_ID = "tts.openai_tts_irodori"


def speak(origin: str, token: str, text: str) -> bytes:
    """Home Assistantに、音声アシスタントと同じエンティティで読み上げさせます。"""
    result = post_json(
        f"{origin}/api/tts_get_url",
        {"engine_id": ENTITY_ID, "message": text, "language": "ja"},
        token,
    )
    # 音声は、URLを取りに行った時に作られます。
    # 宛先はテストが渡すコンテナのアドレスだけです。
    with urlopen(f"{origin}{result['path']}", timeout=60) as response:  # noqa: S310
        return response.read()


def test(
    hass: NspawnMachine,
    host: NspawnMachine,
    storage_dir: str,
    origin: str,
    address: str,
    port: int,
    irodori_port: int,
    client_id: str,
    username: str,
    password: str,
) -> None:
    """`irodori_port`は、`hass`の中で動かす読み上げのサーバのポートです。"""

    def wait_storage(key: str, text: str) -> dict[str, Any]:
        """状態のファイルに`text`が書かれるまで待って、中身を返します。

        Home Assistantは、状態のファイルへ少し遅れて書き込みます。
        """
        path = path_in(hass, f"{storage_dir}/{key}")
        content = wait_for(
            lambda: path.read_text() if path.exists() else "",
            lambda content: text in content,
            datetime.timedelta(seconds=120),
        )
        return json.loads(content)

    hass.start()

    registry = wait_storage("core.entity_registry", ENTITY_ID)
    [entity] = [e for e in registry["data"]["entities"] if e["entity_id"] == ENTITY_ID]
    declared_id = entity["config_entry_id"]
    # 音声アシスタントは、最初の起動の途中で作られます。
    wait_storage("assist_pipeline.pipelines", "preferred_item")

    # サーバが断ると、Home Assistantは音声を返しません。
    # 複数の文は、登録していない声だと断られます。
    hass.wait_for_open_port(irodori_port, "::1", timeout=datetime.timedelta(seconds=60))
    host.wait_for_open_port(port, address, timeout=datetime.timedelta(seconds=120))
    with network_of(host):
        token = login(origin, client_id, username, password)
        assert token is not None
        audio = speak(origin, token, "おかえりなさい。リビングの照明をつけました。")
    # 128kbpsのMP3なので、1秒より長い音声です。
    assert len(audio) > 16000, len(audio)

    # 画面で宣言した項目を変えて、他の接続先を足した後の状態にします。
    hass.succeed("systemctl stop home-assistant.service")
    entries_file = path_in(hass, f"{storage_dir}/core.config_entries")
    storage = json.loads(entries_file.read_text())
    [declared] = [e for e in storage["data"]["entries"] if e["entry_id"] == declared_id]
    url = declared["data"]["url"]
    other = copy.deepcopy(declared) | {"entry_id": "other", "subentries": []}
    other["data"]["url"] = "http://other.example/v1/audio/speech"
    declared["data"]["url"] = "http://changed.example/v1/audio/speech"
    storage["data"]["entries"].append(other)
    entries_file.write_text(json.dumps(storage))
    hass.succeed("systemctl start home-assistant.service")

    # 宣言した項目だけが元に戻って、他の接続先は残ります。
    storage = json.loads(entries_file.read_text())
    urls = {
        e["entry_id"]: e["data"]["url"]
        for e in storage["data"]["entries"]
        if e["domain"] == DOMAIN
    }
    assert urls == {declared_id: url, "other": other["data"]["url"]}, urls

    pipelines = wait_storage("assist_pipeline.pipelines", "preferred_item")
    engines = [(p["tts_engine"], p["tts_language"]) for p in pipelines["data"]["items"]]
    assert engines == [(ENTITY_ID, "ja")], pipelines
