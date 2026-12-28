# homeassistantはHome AssistantのPythonの環境にだけあり、
# 型検査の環境(`test/python-pyright.nix`)には無いので、読み込んだものの型が分からない。
# pyright: reportMissingImports=false
# pyright: reportUnknownVariableType=false
# pyright: reportUnknownMemberType=false
# pyright: reportUnknownArgumentType=false
# pyright: reportUnknownParameterType=false
# pyright: reportUntypedFunctionDecorator=false
"""自動化がHome Assistantの中で、決めた時にだけ操作を送るか確かめる。

使い方: <設定とカスタムコンポーネントと、SwitchBotのエンティティのIDのJSON>

センサーの状態を直に書き込み、送られた操作を見る。
"""

import asyncio
import json
import sys
import tempfile
from collections.abc import Sequence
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
DINING_LIGHT = "switch.rihinkurumu_taininkunoraito"
DINING_PRESENCE = "binary_sensor.dining_presence"
DINING_LEVEL = "sensor.dining_light_level"
HUB_MOTIONS = [
    "binary_sensor.rihinkurumu_hub3_8a47_motion",
    "binary_sensor.rihinkurumu_hahu3_motion",
]
HUB_LEVELS = [
    "sensor.rihinkurumu_hub3_8a47_light_level",
    "sensor.rihinkurumu_hahu3_light_level",
]
FULL = ("switch.turn_on", DINING_LIGHT)
DIM = (DINING_LIGHT, "常夜灯")
GOOD_MORNING = (LIGHT, "パソコンくっきり")
ALL_LIGHTS_BUTTON = "event.hub3_all_lights_button"
AUTO_LIGHTING_BUTTON = "event.hub3_auto_lighting_button"
PAUSED = "input_boolean.auto_lighting_paused"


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
            # 照明はクラウドの統合が作るもので、`switchbot-fallback.nix`では宣言していない。
            if used not in [*self.entities, LIGHT, DINING_LIGHT]:
                sys.exit(f"{used}は`switchbot-fallback.nix`にありません")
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
    """SwitchBotのクラウドのAPIの代わりに、押されたリモコンとボタンを記録する。"""

    def __init__(self) -> None:
        self.pressed: list[tuple[str, str]] = []

    async def send_command(
        self, device_id: str, command: str, command_type: str
    ) -> None:
        if command_type != "customize":
            sys.exit(f"ボタンの名前ではない命令です: {command_type}")
        # APIはアプリに表示される名前でも拒否することがあるので、
        # 実際の照明で受け付けられた名前だけを通す。
        if (device_id, command) not in [DIM, GOOD_MORNING]:
            sys.exit(f"実際の照明で確かめていないボタンです: {device_id} {command}")
        self.pressed.append((device_id, command))

    def expect(self, situation: str, expected: Sequence[tuple[str, str]]) -> None:
        if self.pressed != expected:
            sys.exit(f"{situation}: {self.pressed} != {expected}")
        self.pressed.clear()


def add_lights(hass: core.HomeAssistant) -> FakeApi:
    """SwitchBot Cloudの統合が作るリモコンのエンティティを、統合を動かさずに用意する。

    見分けやすいように、機器のIDはエンティティのIDと同じにする。
    """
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
    for light in [LIGHT, DINING_LIGHT]:
        entity_registry.async_get(hass).async_get_or_create(
            "switch",
            "switchbot_cloud",
            light,
            suggested_object_id=light.removeprefix("switch."),
            config_entry=entry,
        )
    return api


async def advance(hass: core.HomeAssistant, seconds: float) -> None:
    """待たずに、その秒数の間に動くはずのタイマーを動かす。"""
    for timer in list(hass.loop._scheduled):
        if not timer.cancelled() and timer.when() - hass.loop.time() <= seconds:
            timer._run()
            timer.cancel()
    await hass.async_block_till_done()


class DiningChecker:
    sensors = (*HUB_MOTIONS, DINING_PRESENCE)

    def __init__(self, checker: Checker, api: FakeApi) -> None:
        self.checker = checker
        self.hass = checker.hass
        self.api = api

    async def write(self, state: str, *entity_ids: str) -> None:
        for entity_id in entity_ids:
            await self.checker.expect(entity_id, state, [])

    async def detect(self, sensor: str, expected: list[tuple[str, str]]) -> None:
        await self.write("off", sensor)
        await self.checker.expect(sensor, "on", expected)

    async def press_hub(
        self, button: str, pressed_at: str, expected: list[tuple[str, str]]
    ) -> None:
        self.checker.calls.clear()
        self.hass.states.async_set(button, pressed_at)
        await self.hass.async_block_till_done()
        if self.checker.calls != expected:
            sys.exit(f"{button}が{pressed_at}の時: {self.checker.calls} != {expected}")

    def expect_paused(self, expected: str) -> None:
        state = self.hass.states.get(PAUSED)
        if state is None or state.state != expected:
            sys.exit(f"{PAUSED}が{expected}になっていません: {state}")

    async def check_presence(self) -> None:
        await self.write("off", *self.sensors)
        await self.write("8", *HUB_LEVELS)
        await self.write("12", DINING_LEVEL)
        # 明るければ点けない。
        await self.write("on", *self.sensors)
        # ハブ3の片方だけが暗さを伝えていても点ける。
        for dark, bright in [HUB_LEVELS, reversed(HUB_LEVELS)]:
            await self.write("8", bright)
            await self.write("3", dark)
            for sensor in self.sensors:
                await self.detect(sensor, [FULL])
        # 境目の1つ上では点けない。
        for levels, value, dark in [
            (HUB_LEVELS, "4", "3"),
            ([DINING_LEVEL], "14", "13"),
        ]:
            await self.write(value, *levels)
            await self.detect(HUB_MOTIONS[0], [])
            await self.write(dark, *levels)

    async def check_absence(self) -> None:
        self.api.pressed.clear()
        await self.write("off", DINING_PRESENCE)
        await advance(self.hass, 290)
        self.api.expect("居なくなって5分経つ前", [])
        await advance(self.hass, 301)
        self.api.expect("居なくなって5分経った時", [DIM])
        # 途中で戻ってきたら暗くしない。
        await self.checker.expect(DINING_PRESENCE, "on", [FULL])
        await self.detect(DINING_PRESENCE, [FULL])
        await advance(self.hass, 301)
        self.api.expect("5分経つ前に戻ってきた時", [])

    async def check_buttons(self) -> None:
        # 全点灯のボタンでダイニングの照明だけを点けて、自動管理を止める。
        self.expect_paused("off")
        await self.press_hub(ALL_LIGHTS_BUTTON, "2026-12-28T12:00:00.000+00:00", [FULL])
        self.expect_paused("on")
        await self.write("off", *self.sensors)
        await advance(self.hass, 301)
        await self.write("on", *self.sensors)

        # 自動管理のボタンで元に戻す。
        await self.press_hub(AUTO_LIGHTING_BUTTON, "2026-12-28T12:10:00.000+00:00", [])
        self.expect_paused("off")
        await self.detect(HUB_MOTIONS[0], [FULL])

        # ハブ3が途切れて戻っただけの時は、押されたことにしない。
        for state in [UNAVAILABLE, "2026-12-28T12:00:00.000+00:00"]:
            await self.press_hub(ALL_LIGHTS_BUTTON, state, [])
            self.expect_paused("off")
        self.api.expect("自動管理を止めている間とボタンを押した時", [])


async def check_good_morning(checker: Checker, api: FakeApi) -> None:
    hass = checker.hass
    automation = next(
        state.entity_id
        for state in hass.states.async_all("automation")
        if state.attributes["id"] == "good_morning_ncaq"
    )
    for presence, expected in [
        ("off", []),
        ("on", [GOOD_MORNING]),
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
        api.expect(f"在室が{presence}のおはよう", expected)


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
    automation: list[dict[str, Any]],
    input_boolean: dict[str, Any],
    custom_components: list[str],
    entities: list[str],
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
            ("input_boolean", {"input_boolean": input_boolean}),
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
        api = add_lights(hass)
        await check_good_morning(checker, api)
        dining = DiningChecker(checker, api)
        await dining.check_presence()
        await dining.check_absence()
        await dining.check_buttons()
        await check_unknown_remote(hass)
        print(f"{len(automation)}個の自動化の動きを確かめました")
        await hass.async_stop(force=True)


arguments = json.loads(Path(sys.argv[1]).read_text(encoding="utf-8"))
asyncio.run(main(**arguments))
