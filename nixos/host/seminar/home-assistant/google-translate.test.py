import datetime
import json
from typing import Any

from nspawn_filesystem import path_in
from polling import wait_for
from test_driver.machine import NspawnMachine

DOMAIN = "google_translate"


def test(hass: NspawnMachine, storage_dir: str) -> None:
    entries_file = path_in(hass, f"{storage_dir}/core.config_entries")
    entities_file = path_in(hass, f"{storage_dir}/core.entity_registry")
    devices_file = path_in(hass, f"{storage_dir}/core.device_registry")

    def entities() -> list[dict[str, Any]]:
        if not entities_file.exists():
            return []
        registry = json.loads(entities_file.read_text())
        return [e for e in registry["data"]["entities"] if e["platform"] == DOMAIN]

    hass.start()
    [entity] = wait_for(entities, bool, datetime.timedelta(seconds=120))

    # 英語の項目を画面から足して、エンティティとデバイスもできた後の状態にします。
    hass.succeed("systemctl stop home-assistant.service")

    def add_english(file_entries: list[dict[str, Any]], key: str, value: str) -> None:
        """`key`が`value`の日本語のものを写して、英語のものを足します。"""
        [japanese] = [item for item in file_entries if item[key] == value]
        text = json.dumps(japanese)
        for name in ("config_entry_id", "device_id", "entity_id", "id"):
            text = text.replace(entity[name], f"{entity[name]}_en")
        file_entries.append(json.loads(text))

    for file, kind, key, value in (
        (entries_file, "entries", "entry_id", entity["config_entry_id"]),
        (entities_file, "entities", "id", entity["id"]),
        (devices_file, "devices", "id", entity["device_id"]),
    ):
        storage = json.loads(file.read_text())
        add_english(storage["data"][kind], key, value)
        file.write_text(json.dumps(storage))
    assert len(entities()) == 2, entities()
    hass.succeed("systemctl start home-assistant.service")

    storage = json.loads(entries_file.read_text())
    languages = [
        e["data"]["language"]
        for e in storage["data"]["entries"]
        if e["domain"] == DOMAIN
    ]
    assert languages == ["ja"], languages
    # 起動し終えてから片付けて、状態のファイルへ少し遅れて書き込みます。
    remaining = wait_for(
        entities,
        lambda found: len(found) == 1,
        datetime.timedelta(seconds=180),
    )
    assert remaining[0]["entity_id"] == entity["entity_id"], remaining
