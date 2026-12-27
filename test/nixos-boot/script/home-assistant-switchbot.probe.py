# homeassistantはHome AssistantのPythonの環境にだけあり、
# 型検査の環境(`test/python-pyright.nix`)には無いので、読み込んだものの型が分からない。
# pyright: reportMissingImports=false
# pyright: reportUnknownVariableType=false
# pyright: reportUnknownMemberType=false
# pyright: reportUnknownArgumentType=false
# pyright: reportUnknownParameterType=false
# pyright: reportUntypedFunctionDecorator=false
"""BluetoothとクラウドをまとめたエンティティがHome Assistantの中で切り替わるか確かめる。

使い方: <`template`の設定のJSON>

元のエンティティの状態を直に書き込み、まとめたエンティティの状態と、操作が送られる先を見る。
"""

import asyncio
import json
import sys
import tempfile
from pathlib import Path
from typing import Any

from homeassistant import bootstrap, config_entries, core, loader, setup

UNAVAILABLE = "unavailable"


class Checker:
    def __init__(self, hass: core.HomeAssistant) -> None:
        self.hass = hass
        self.calls: list[dict[str, Any]] = []
        hass.bus.async_listen("call_service", self._record)

    @core.callback
    def _record(self, event: core.Event) -> None:
        self.calls.append(event.data["service_data"])

    async def set(
        self, entity_id: str, state: str, attributes: dict[str, Any] | None = None
    ) -> None:
        self.hass.states.async_set(entity_id, state, attributes)
        await self.hass.async_block_till_done()

    def expect(
        self, entity_id: str, expected: object, attribute: str | None = None
    ) -> None:
        state = self.hass.states.get(entity_id)
        if state is None:
            sys.exit(f"{entity_id}がありません")
        actual = state.state if attribute is None else state.attributes.get(attribute)
        if actual != expected:
            sys.exit(f"{entity_id} {attribute or ''}: {actual!r} != {expected!r}")

    async def expect_call(
        self,
        service: str,
        entity_id: str,
        data: dict[str, Any],
        source: str,
        source_data: dict[str, Any],
    ) -> None:
        """まとめたエンティティへの操作が、元のエンティティの1つにだけ届くことを見る。"""
        domain, name = service.split(".")
        self.calls.clear()
        await self.hass.services.async_call(
            domain, name, {"entity_id": entity_id, **data}, blocking=True
        )
        await self.hass.async_block_till_done()
        # 先頭は、まとめたエンティティへの操作そのもの。
        forwarded = self.calls[1:]
        if forwarded != [{"entity_id": [source], **source_data}]:
            sys.exit(f"{service} {data}: {forwarded} != {source} {source_data}")


async def check_state(
    checker: Checker, merged: str, bluetooth: str, cloud: str, values: tuple[str, str]
) -> None:
    from_bluetooth, from_cloud = values
    await checker.set(bluetooth, from_bluetooth)
    await checker.set(cloud, from_cloud)
    checker.expect(merged, from_bluetooth)
    for missing in [UNAVAILABLE, "unknown"]:
        await checker.set(bluetooth, missing)
        checker.expect(merged, from_cloud)
    await checker.set(cloud, UNAVAILABLE)
    checker.expect(merged, UNAVAILABLE)
    # 戻ってきたらBluetoothに戻る。
    await checker.set(bluetooth, from_bluetooth)
    checker.expect(merged, from_bluetooth)


async def check_switch(
    checker: Checker, merged: str, bluetooth: str, cloud: str
) -> None:
    for bluetooth_state, source in [("off", bluetooth), (UNAVAILABLE, cloud)]:
        await checker.set(bluetooth, bluetooth_state)
        await checker.set(cloud, "off")
        for service in ["switch.turn_on", "switch.turn_off"]:
            await checker.expect_call(service, merged, {}, source, {})


async def check_fan(checker: Checker, merged: str, bluetooth: str, cloud: str) -> None:
    await checker.set(
        bluetooth,
        "on",
        {"percentage": 40, "preset_mode": "custom_natural", "oscillating": True},
    )
    # クラウドは、直接風のモードでない間は風量を持たない。
    await checker.set(cloud, "on", {"preset_mode": "direct"})
    checker.expect(merged, 40, "percentage")
    checker.expect(merged, "custom_natural", "preset_mode")
    checker.expect(merged, True, "oscillating")
    await checker.expect_call(
        "fan.set_preset_mode",
        merged,
        {"preset_mode": "normal"},
        bluetooth,
        {"preset_mode": "normal"},
    )
    await checker.expect_call(
        "fan.oscillate",
        merged,
        {"oscillating": False},
        bluetooth,
        {"oscillating": False},
    )

    await checker.set(bluetooth, UNAVAILABLE)
    checker.expect(merged, 0, "percentage")
    checker.expect(merged, "normal", "preset_mode")
    for mode, cloud_mode in [
        ("normal", "direct"),
        ("sleep", "sleep"),
        ("custom_natural", "natural"),
    ]:
        await checker.expect_call(
            "fan.set_preset_mode",
            merged,
            {"preset_mode": mode},
            cloud,
            {"preset_mode": cloud_mode},
        )
    await checker.expect_call(
        "fan.set_percentage", merged, {"percentage": 70}, cloud, {"percentage": 70}
    )
    await checker.expect_call("fan.turn_off", merged, {}, cloud, {})


async def main(template: list[dict[str, Any]], sources: dict[str, list[str]]) -> None:
    with tempfile.TemporaryDirectory() as directory:
        hass = core.HomeAssistant(directory)
        # 足りない依存をインストールしようとせずに、そのまま失敗させる。
        hass.config.skip_pip = True
        loader.async_setup(hass)
        hass.config_entries = config_entries.ConfigEntries(hass, {})
        await bootstrap.async_load_base_functionality(hass)
        for component, config in [
            ("homeassistant", {}),
            ("template", {"template": template}),
        ]:
            if not await setup.async_setup_component(hass, component, config):
                sys.exit(f"{component}を読み込めません")
        await hass.async_start()
        await hass.async_block_till_done()

        checker = Checker(hass)
        for merged, (bluetooth, cloud) in sources.items():
            domain = merged.split(".")[0]
            values = ("21.5", "19") if domain == "sensor" else ("off", "on")
            await check_state(checker, merged, bluetooth, cloud, values)
            if domain == "switch":
                await check_switch(checker, merged, bluetooth, cloud)
            if domain == "fan":
                await check_fan(checker, merged, bluetooth, cloud)
        print(f"{len(sources)}個のエンティティの切り替わりを確かめました")
        await hass.async_stop(force=True)


arguments = json.loads(Path(sys.argv[1]).read_text(encoding="utf-8"))
asyncio.run(main(arguments["template"], arguments["sources"]))
