import copy
import datetime
import json
import shlex
from typing import Any

from test_driver.machine import NspawnMachine

ENTITY_ID = "stt.faster_whisper"


def test(hass: NspawnMachine, storage_dir: str, host_name: str) -> None:
    def wait_storage(key: str, text: str) -> dict[str, Any]:
        """状態のファイルに`text`が書かれるまで待って、中身を返します。

        Home Assistantは、状態のファイルへ少し遅れて書き込みます。
        """
        path = f"{storage_dir}/{key}"
        hass.wait_until_succeeds(
            f"grep --quiet --fixed-strings {shlex.quote(text)} {path}",
            timeout=datetime.timedelta(seconds=120),
        )
        return json.loads(hass.succeed(f"cat {path}"))

    hass.start()

    # エンティティは、統合がサーバに繋がって、音声認識ができると分かってから作られます。
    registry = wait_storage("core.entity_registry", ENTITY_ID)
    [entity] = [e for e in registry["data"]["entities"] if e["entity_id"] == ENTITY_ID]
    declared_id = entity["config_entry_id"]
    # 音声アシスタントは、最初の起動の途中で作られます。
    wait_storage("assist_pipeline.pipelines", "preferred_item")

    # 画面で宣言した項目を変えて、他の接続先を足した後の状態にします。
    hass.succeed("systemctl stop home-assistant.service")
    entries_path = f"{storage_dir}/core.config_entries"
    storage = json.loads(hass.succeed(f"cat {entries_path}"))
    [declared] = [e for e in storage["data"]["entries"] if e["entry_id"] == declared_id]
    other = copy.deepcopy(declared) | {"entry_id": "other"}
    other["data"]["host"] = "other.example"
    declared["data"]["host"] = "changed.example"
    storage["data"]["entries"].append(other)
    hass.succeed(
        f"printf '%s' {shlex.quote(json.dumps(storage))} >{entries_path}",
        "systemctl start home-assistant.service",
    )

    # 宣言した項目だけが元に戻って、他の接続先は残ります。
    storage = json.loads(hass.succeed(f"cat {entries_path}"))
    hosts = {
        e["entry_id"]: e["data"]["host"]
        for e in storage["data"]["entries"]
        if e["domain"] == "wyoming"
    }
    assert hosts == {declared_id: host_name, "other": "other.example"}, hosts

    pipelines = wait_storage("assist_pipeline.pipelines", "preferred_item")
    engines = [(p["stt_engine"], p["stt_language"]) for p in pipelines["data"]["items"]]
    assert engines == [(ENTITY_ID, "ja")], pipelines
