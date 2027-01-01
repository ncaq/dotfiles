import copy
import datetime
import http.client
import json
from typing import Any
from urllib.parse import urlsplit

from nspawn_filesystem import path_in
from nspawn_network import network_of
from polling import wait_for
from test_driver.machine import NspawnMachine

DOMAIN = "openai_tts"
ENTITY_ID = "tts.openai_tts_irodori"


def speak(url: str, profile: dict[str, Any], text: str) -> bytes:
    """統合が宣言した項目から組み立てるのと同じ要求を、同じマシンのサーバへ送ります。"""
    target = urlsplit(url)
    # 名前は`/etc/hosts`にしか無く、test driverからは引けません。
    connection = http.client.HTTPConnection("::1", target.port, timeout=120)
    try:
        connection.request(
            "POST",
            target.path,
            json.dumps(
                {
                    "model": profile["model"],
                    "input": text,
                    "response_format": profile["audio_format"],
                    "voice": profile["voice"],
                }
            ),
            {"Content-Type": "application/json"},
        )
        response = connection.getresponse()
        body = response.read()
        assert response.status == 200, body
    finally:
        connection.close()
    return body


def test(hass: NspawnMachine, storage_dir: str, port: int) -> None:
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

    # 宣言した接続先とモデルと声で、複数の文を読み上げられます。
    entries_file = path_in(hass, f"{storage_dir}/core.config_entries")
    storage = json.loads(entries_file.read_text())
    [declared] = [e for e in storage["data"]["entries"] if e["entry_id"] == declared_id]
    [profile] = declared["subentries"]
    hass.wait_for_open_port(port, "::1", timeout=datetime.timedelta(seconds=60))
    with network_of(hass):
        audio = speak(
            declared["data"]["url"],
            profile["data"],
            "おかえりなさい。リビングの照明をつけました。",
        )
    # 128kbpsなので、1秒より長い音声です。
    assert len(audio) > 16000, len(audio)

    # 画面で宣言した項目を変えて、他の接続先を足した後の状態にします。
    hass.succeed("systemctl stop home-assistant.service")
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
