import datetime
import json
from typing import Any

from nspawn_filesystem import path_in
from polling import wait_for
from test_driver.machine import NspawnMachine


def test(
    hass: NspawnMachine, storage_dir: str, port: int, declared: dict[str, Any]
) -> None:
    """`declared`は、宣言した音声アシスタントです。"""
    pipelines_file = path_in(hass, f"{storage_dir}/assist_pipeline.pipelines")
    entries_file = path_in(hass, f"{storage_dir}/core.config_entries")

    def read_pipelines() -> dict[str, Any]:
        if not pipelines_file.exists():
            return {}
        return json.loads(pipelines_file.read_text())

    hass.start()
    # 起動する前に書くのは最初の版の形なので、
    # Home Assistantは読み込んだ時に今の版の形へ変換して書き戻します。
    pipelines = wait_for(
        read_pipelines,
        lambda content: content.get("minor_version", 1) > 1,
        datetime.timedelta(seconds=120),
    )
    assert pipelines["data"] == {"items": [declared], "preferred_item": declared["id"]}
    hass.wait_for_open_port(port, "::1", timeout=datetime.timedelta(seconds=120))
    # 項目が足りないと、音声アシスタントの準備が例外で止まります。
    hass.fail(
        "journalctl --unit=home-assistant.service"
        " | grep 'Error during setup of component assist_pipeline'"
    )

    # 画面で宣言したものを変えて、他の音声アシスタントとClaudeの統合を足した後の状態にします。
    hass.succeed("systemctl stop home-assistant.service")
    other = declared | {"id": "other", "name": "other", "stt_engine": None}
    pipelines["data"] = {
        "items": [declared | {"name": "changed", "tts_engine": None}, other],
        "preferred_item": "other",
    }
    pipelines_file.write_text(json.dumps(pipelines))

    def subentry(kind: str) -> dict[str, Any]:
        return {
            "subentry_id": kind,
            "subentry_type": kind,
            "title": kind,
            "unique_id": None,
            "data": {"chat_model": "changed", "city": "city"},
        }

    entries = json.loads(entries_file.read_text())
    template = entries["data"]["entries"][0]
    entries["data"]["entries"].append(
        template
        | {
            "entry_id": "claude",
            "domain": "anthropic",
            "title": "Claude",
            "version": 2,
            "minor_version": 5,
            "unique_id": None,
            "data": {"api_key": "dummy"},
            "subentries": [subentry("conversation"), subentry("ai_task_data")],
        }
    )
    entries_file.write_text(json.dumps(entries))
    hass.succeed("systemctl start home-assistant.service")

    # 宣言したものだけが元に戻って、他の音声アシスタントは残ります。
    data = json.loads(pipelines_file.read_text())["data"]
    assert {p["id"]: p for p in data["items"]} == {
        declared["id"]: declared,
        "other": other,
    }, data
    assert data["preferred_item"] == declared["id"], data

    entries = json.loads(entries_file.read_text())
    [claude] = [e for e in entries["data"]["entries"] if e["entry_id"] == "claude"]
    agents = {s["subentry_type"]: s["data"] for s in claude["subentries"]}
    assert agents["conversation"]["chat_model"].startswith("claude-"), agents
    # 宣言していない項目とAI Taskには触りません。
    assert agents["conversation"]["city"] == "city", agents
    assert agents["ai_task_data"]["chat_model"] == "changed", agents
