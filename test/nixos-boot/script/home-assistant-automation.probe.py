# homeassistantはHome AssistantのPythonの環境にだけあり、
# 型検査の環境(`test/python-pyright.nix`)には無いので、読み込んだものの型が分からない。
# pyright: reportMissingImports=false
# pyright: reportUnknownVariableType=false
# pyright: reportUnknownMemberType=false
# pyright: reportUnknownArgumentType=false
# pyright: reportUnknownParameterType=false
# pyright: reportUntypedFunctionDecorator=false
"""自動化がHome Assistantの中で、決めた時にだけ操作を送るか確かめる。

使い方: <`automation`の設定と、宣言されているエンティティのIDのJSON>

センサーの状態を直に書き込み、送られた操作を見る。
"""

import asyncio
import json
import sys
import tempfile
from pathlib import Path
from typing import Any

from homeassistant import bootstrap, config_entries, core, loader, setup

UNAVAILABLE = "unavailable"

CO2 = "sensor.ncaq_room_co2"
PRESENCE = "binary_sensor.ncaq_room_presence"
DOOR = "binary_sensor.ncaq_room_door"
VENTILATION_ON = ("switch.turn_on", "switch.ventilation_fan")
VENTILATION_OFF = ("switch.turn_off", "switch.ventilation_fan")
CIRCULATOR_ON = ("fan.turn_on", "fan.ncaq_room_circulator")
CIRCULATOR_OFF = ("fan.turn_off", "fan.ncaq_room_circulator")


class Checker:
    def __init__(self, hass: core.HomeAssistant, entities: list[str]) -> None:
        self.hass = hass
        self.entities = entities
        self.calls: list[tuple[str, str]] = []
        for service in [
            "switch.turn_on",
            "switch.turn_off",
            "fan.turn_on",
            "fan.turn_off",
        ]:
            hass.services.async_register(*service.split("."), self._record)

    @core.callback
    def _record(self, call: core.ServiceCall) -> None:
        self.calls.extend(
            (f"{call.domain}.{call.service}", entity_id)
            for entity_id in call.data["entity_id"]
        )

    async def expect(
        self, entity_id: str, state: str, expected: list[tuple[str, str]]
    ) -> None:
        """状態を書き込んだ時に、過不足なく`expected`の操作が送られることを見る。"""
        for used in [entity_id, *(target for _, target in expected)]:
            if used not in self.entities:
                sys.exit(f"{used}は宣言されていません")
        self.calls.clear()
        self.hass.states.async_set(entity_id, state)
        await self.hass.async_block_till_done()
        if self.calls != expected:
            sys.exit(f"{entity_id}を{state}にした時: {self.calls} != {expected}")


async def check_ventilation(checker: Checker) -> None:
    await checker.expect(PRESENCE, "on", [])
    await checker.expect(CO2, "900", [])
    await checker.expect(CO2, "1001", [VENTILATION_ON])
    # 超えている間に何度も送らない。
    await checker.expect(CO2, "1200", [])
    await checker.expect(CO2, "801", [])
    await checker.expect(CO2, "799", [VENTILATION_OFF])

    # 人が居なければ、十分に下がるまで回し続ける。
    await checker.expect(PRESENCE, "off", [])
    await checker.expect(CO2, "1001", [VENTILATION_ON])
    await checker.expect(CO2, "799", [])
    await checker.expect(CO2, "501", [])
    await checker.expect(CO2, "499", [VENTILATION_OFF])


async def check_circulator(checker: Checker) -> None:
    await checker.expect(DOOR, "off", [])
    await checker.expect(DOOR, "on", [CIRCULATOR_ON])
    await checker.expect(DOOR, "off", [CIRCULATOR_OFF])
    # 途切れて戻っただけでは動かさない。
    for state in ["off", "on"]:
        await checker.expect(DOOR, UNAVAILABLE, [])
        await checker.expect(DOOR, state, [])


async def main(automation: list[dict[str, Any]], entities: list[str]) -> None:
    with tempfile.TemporaryDirectory() as directory:
        hass = core.HomeAssistant(directory)
        # 足りない依存をインストールしようとせずに、そのまま失敗させる。
        hass.config.skip_pip = True
        loader.async_setup(hass)
        hass.config_entries = config_entries.ConfigEntries(hass, {})
        await bootstrap.async_load_base_functionality(hass)
        checker = Checker(hass, entities)
        for component, config in [
            ("homeassistant", {}),
            ("automation", {"automation": automation}),
        ]:
            if not await setup.async_setup_component(hass, component, config):
                sys.exit(f"{component}を読み込めません")
        await hass.async_start()
        await hass.async_block_till_done()

        # 設定に誤りのある自動化は、利用不可のエンティティになる。
        states = [state.state for state in hass.states.async_all("automation")]
        if states != ["on"] * len(automation):
            sys.exit(f"動いていない自動化があります: {states}")

        await check_ventilation(checker)
        await check_circulator(checker)
        print(f"{len(automation)}個の自動化の動きを確かめました")
        await hass.async_stop(force=True)


arguments = json.loads(Path(sys.argv[1]).read_text(encoding="utf-8"))
asyncio.run(main(arguments["automation"], arguments["entities"]))
