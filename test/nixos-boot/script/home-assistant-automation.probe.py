# homeassistantはHome AssistantのPythonの環境にだけあり、
# 型検査の環境(`test/python-pyright.nix`)には無いので、読み込んだものの型が分からない。
# pyright: reportMissingImports=false
# pyright: reportUnknownVariableType=false
# pyright: reportUnknownMemberType=false
# pyright: reportUnknownArgumentType=false
# pyright: reportUnknownParameterType=false
# pyright: reportUntypedFunctionDecorator=false
"""自動化がHome Assistantの中で、決めた時にだけ操作を送るか確かめる。

使い方: <`automation`の設定と、カスタムコンポーネントと、宣言されているエンティティのIDのJSON>

センサーの状態を直に書き込み、送られた操作を見る。
"""

import asyncio
import json
import sys
import tempfile
from pathlib import Path
from types import MappingProxyType, SimpleNamespace
from typing import Any

from homeassistant import bootstrap, config_entries, core, exceptions, loader, setup
from homeassistant.helpers import entity_registry

UNAVAILABLE = "unavailable"

CO2 = "sensor.ncaq_room_co2"
PRESENCE = "binary_sensor.ncaq_room_presence"
DOOR = "binary_sensor.ncaq_room_door"
VENTILATION_ON = ("switch.turn_on", "switch.ventilation_fan")
VENTILATION_OFF = ("switch.turn_off", "switch.ventilation_fan")
CIRCULATOR_ON = ("fan.turn_on", "fan.ncaq_room_circulator")
CIRCULATOR_OFF = ("fan.turn_off", "fan.ncaq_room_circulator")
LIGHT = "switch.ncaq_room_light"
LIGHT_DEVICE = "02-202612280000-00000000"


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


class FakeApi:
    """SwitchBotのクラウドのAPIの代わりに、送られた命令を記録する。"""

    def __init__(self) -> None:
        self.commands: list[tuple[str, str, str]] = []

    async def send_command(
        self, device_id: str, command: str, command_type: str
    ) -> None:
        self.commands.append((device_id, command, command_type))


def add_light(hass: core.HomeAssistant) -> FakeApi:
    """SwitchBot Cloudの統合が作るリモコンのエンティティを、統合を動かさずに用意する。"""
    api = FakeApi()
    entry = config_entries.ConfigEntry(
        data={},
        discovery_keys=MappingProxyType({}),
        domain="switchbot_cloud",
        minor_version=1,
        options={},
        source=config_entries.SOURCE_USER,
        state=config_entries.ConfigEntryState.LOADED,
        subentries_data=None,
        title="SwitchBot Cloud",
        unique_id=None,
        version=1,
    )
    entry.runtime_data = SimpleNamespace(api=api)
    hass.config_entries._entries[entry.entry_id] = entry
    entity_registry.async_get(hass).async_get_or_create(
        "switch",
        "switchbot_cloud",
        LIGHT_DEVICE,
        suggested_object_id=LIGHT.removeprefix("switch."),
        config_entry=entry,
    )
    return api


async def check_good_morning(checker: Checker) -> None:
    hass = checker.hass
    api = add_light(hass)
    automation = next(
        state.entity_id
        for state in hass.states.async_all("automation")
        if state.attributes["id"] == "good_morning_ncaq"
    )
    for presence, expected in [
        ("off", []),
        ("on", [(LIGHT_DEVICE, "パソコンくっきり", "customize")]),
    ]:
        await checker.expect(PRESENCE, presence, [])
        # 時刻を待たずに、条件から先だけを動かす。
        await hass.services.async_call(
            "automation",
            "trigger",
            {"entity_id": automation, "skip_condition": False},
            blocking=True,
        )
        await hass.async_block_till_done()
        if api.commands != expected:
            sys.exit(f"在室が{presence}のおはよう: {api.commands} != {expected}")


async def check_unknown_remote(hass: core.HomeAssistant) -> None:
    """エンティティの名前が変わった時に、黙って何もしないままにならないことを見る。"""
    try:
        await hass.services.async_call(
            "switchbot_remote",
            "press_button",
            {"entity_id": "switch.unknown", "button": "全灯"},
            blocking=True,
        )
    except exceptions.ServiceValidationError:
        return
    sys.exit("知らないリモコンのボタンを押せたことになっています")


async def main(
    automation: list[dict[str, Any]], custom_components: list[str], entities: list[str]
) -> None:
    with tempfile.TemporaryDirectory() as directory:
        for component in map(Path, custom_components):
            link = Path(directory) / "custom_components" / component.name
            link.parent.mkdir(exist_ok=True)
            link.symlink_to(component)
        hass = core.HomeAssistant(directory)
        # 足りない依存をインストールしようとせずに、そのまま失敗させる。
        hass.config.skip_pip = True
        loader.async_setup(hass)
        hass.config_entries = config_entries.ConfigEntries(hass, {})
        await bootstrap.async_load_base_functionality(hass)
        checker = Checker(hass, entities)
        for component, config in [
            ("homeassistant", {}),
            ("switchbot_remote", {"switchbot_remote": {}}),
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
        await check_good_morning(checker)
        await check_unknown_remote(hass)
        print(f"{len(automation)}個の自動化の動きを確かめました")
        await hass.async_stop(force=True)


arguments = json.loads(Path(sys.argv[1]).read_text(encoding="utf-8"))
asyncio.run(
    main(arguments["automation"], arguments["custom_components"], arguments["entities"])
)
