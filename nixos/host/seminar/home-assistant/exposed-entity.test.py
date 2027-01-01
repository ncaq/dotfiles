import datetime
import json
from typing import Any

from nspawn_filesystem import path_in
from polling import wait_for
from test_driver.machine import NspawnMachine


def test(
    hass: NspawnMachine, storage_dir: str, exposed: list[str], declared: list[str]
) -> None:
    """`exposed`は見せるエンティティの、`declared`はテストの中でできるエンティティのIDです。"""
    registry_file = path_in(hass, f"{storage_dir}/core.entity_registry")
    settings_file = path_in(hass, f"{storage_dir}/homeassistant.exposed_entities")
    shown = set(exposed) & set(declared)
    concealed = set(declared) - set(exposed)
    # 見せるものと見せないものの両方が無いと、戻ることを確かめられません。
    assert shown, declared
    assert concealed, declared

    def entities() -> list[dict[str, Any]]:
        if not registry_file.exists():
            return []
        return json.loads(registry_file.read_text())["data"]["entities"]

    def exposed_in_registry() -> set[str]:
        """見せる設定になっているエンティティのIDを返します。"""
        return {
            entity["entity_id"]
            for entity in entities()
            if entity["options"].get("conversation", {}).get("should_expose")
        }

    hass.start()
    # Home Assistantは、状態のファイルへ少し遅れて書き込みます。
    wait_for(
        entities,
        lambda found: set(declared) <= {entity["entity_id"] for entity in found},
        datetime.timedelta(seconds=120),
    )

    # 画面で、見せるものと見せないものを入れ替えた後の状態にします。
    hass.succeed("systemctl stop home-assistant.service")
    registry = json.loads(registry_file.read_text())
    for entity in registry["data"]["entities"]:
        entity["options"]["conversation"] = {
            "should_expose": entity["entity_id"] not in shown
        }
    registry_file.write_text(json.dumps(registry))
    assert exposed_in_registry() >= concealed
    settings = json.loads(settings_file.read_text())
    settings["data"] = {
        "assistants": {"conversation": {"expose_new": True}},
        # 固有のIDを持たないエンティティです。
        "exposed_entities": {
            "sun.sun": {"assistants": {"conversation": {"should_expose": True}}}
        },
    }
    settings_file.write_text(json.dumps(settings))
    hass.succeed("systemctl start home-assistant.service")

    assert exposed_in_registry() == shown
    data = json.loads(settings_file.read_text())["data"]
    assert data["assistants"] == {"conversation": {"expose_new": False}}, data
    assert data["exposed_entities"] == {
        "sun.sun": {"assistants": {"conversation": {"should_expose": False}}}
    }, data
