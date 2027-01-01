import datetime
import json
from typing import Any

from nspawn_filesystem import path_in
from polling import wait_for
from test_driver.machine import NspawnMachine


def test(
    hass: NspawnMachine,
    storage_dir: str,
    declared: list[str],
    hidden: str,
    unexposed: str,
) -> None:
    """`declared`は、テストの中でできるエンティティのIDです。

    `hidden`は隠すと宣言したものの、`unexposed`は見せないと宣言したものの、IDです。
    どちらも画面から追加する統合のエンティティなので、テストの中にはできません。
    """
    registry_file = path_in(hass, f"{storage_dir}/core.entity_registry")
    settings_file = path_in(hass, f"{storage_dir}/homeassistant.exposed_entities")
    hidden_by_user, disabled, shown, *_ = sorted(declared)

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

    # 画面で、見せるものと見せないものを規則と逆にした後の状態にします。
    hass.succeed("systemctl stop home-assistant.service")
    registry = json.loads(registry_file.read_text())
    concealed = {hidden_by_user, disabled, hidden, unexposed}
    [template] = [e for e in registry["data"]["entities"] if e["entity_id"] == shown]
    # 画面から追加した統合のエンティティの代わりです。
    registry["data"]["entities"] += [
        template | {"entity_id": entity_id, "id": entity_id, "unique_id": entity_id}
        for entity_id in (hidden, unexposed)
    ]
    for entity in registry["data"]["entities"]:
        entity_id = entity["entity_id"]
        entity["options"] = entity["options"] | {
            "conversation": {"should_expose": entity_id in concealed}
        }
        if entity_id == hidden_by_user:
            entity["hidden_by"] = "user"
        if entity_id == disabled:
            entity["disabled_by"] = "user"
    registry_file.write_text(json.dumps(registry))
    assert exposed_in_registry() == concealed
    settings = json.loads(settings_file.read_text())

    def legacy(should_expose: bool) -> dict[str, Any]:
        return {"assistants": {"conversation": {"should_expose": should_expose}}}

    settings["data"] = {
        "assistants": {"conversation": {"expose_new": False}},
        # 固有のIDを持たないエンティティです。
        "exposed_entities": {"sun.sun": legacy(False), unexposed: legacy(True)},
    }
    settings_file.write_text(json.dumps(settings))
    hass.succeed("systemctl start home-assistant.service")

    found = exposed_in_registry()
    assert shown in found, found
    # 統合が最初から無効にしているエンティティもあります。
    expected = {
        entity["entity_id"]
        for entity in entities()
        if entity["hidden_by"] is None and entity["disabled_by"] is None
    } - concealed
    assert found == expected, found ^ expected
    data = json.loads(settings_file.read_text())["data"]
    assert data["assistants"] == {"conversation": {"expose_new": True}}, data
    assert data["exposed_entities"] == {
        "sun.sun": legacy(True),
        unexposed: legacy(False),
    }, data
