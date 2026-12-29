# homeassistantはHome AssistantのPythonの環境にだけあり、
# 型検査の環境(`test/python-pyright.nix`)には無いので、読み込んだものの型が分からない。
# pyright: reportMissingImports=false
# pyright: reportUnknownVariableType=false
# pyright: reportUnknownMemberType=false
# pyright: reportUnknownArgumentType=false
# pyright: reportUnknownParameterType=false
# pyright: reportUntypedFunctionDecorator=false
"""自動化がHome Assistantの中で、決めた時にだけ操作を送るか確かめる。

センサーの状態を直に書き込み、送られた操作を見る。
"""

import sys
from collections.abc import AsyncGenerator
from contextlib import asynccontextmanager
from types import MappingProxyType, SimpleNamespace
from typing import Any

from home_assistant_harness import run, running_home_assistant
from homeassistant import config_entries, core, exceptions
from homeassistant.components.switch import DATA_COMPONENT
from homeassistant.components.switchbot_cloud.coordinator import SwitchBotCoordinator
from homeassistant.helpers import entity_registry
from switchbot_api import Remote, SwitchBotConnectionError

UNAVAILABLE = "unavailable"

CO2 = "sensor.ncaq_room_co2"
PRESENCE = "binary_sensor.ncaq_room_presence"
DOOR = "binary_sensor.ncaq_room_door"
LIGHT = "switch.ncaq_room_light"

DINING_PRESENCE = "binary_sensor.dining_presence"
DINING_LEVEL = "sensor.dining_light_level"
DINING_LIGHT = "switch.rihinkurumu_taininkunoraito"
HUB_MOTIONS = [
    "binary_sensor.rihinkurumu_hub3_8a47_motion",
    "binary_sensor.rihinkurumu_hahu3_motion",
]
HUB_LEVELS = [
    "sensor.rihinkurumu_hub3_8a47_light_level",
    "sensor.rihinkurumu_hahu3_light_level",
]
ALL_LIGHTS_BUTTON = "event.hub3_all_lights_button"
AUTO_LIGHTING_BUTTON = "event.hub3_auto_lighting_button"
PAUSED = "input_boolean.auto_lighting_paused"

# 送られた操作か押されたボタンの名前と、その対象。
type Call = tuple[str, str]

VENTILATION_ON: Call = ("switch.turn_on", "switch.ventilation_fan")
VENTILATION_OFF: Call = ("switch.turn_off", "switch.ventilation_fan")
CIRCULATOR_ON: Call = ("fan.turn_on", "fan.ncaq_room_circulator")
CIRCULATOR_OFF: Call = ("fan.turn_off", "fan.ncaq_room_circulator")
GOOD_MORNING: Call = ("パソコンくっきり", LIGHT)
DINING_FULL: Call = ("switch.turn_on", DINING_LIGHT)
DINING_DIM: Call = ("常夜灯", DINING_LIGHT)


class Checker:
    def __init__(self, hass: core.HomeAssistant, entities: set[str]) -> None:
        self.hass = hass
        self.entities = entities
        self.calls: list[Call] = []
        self.switchbot_entry = self._add_switchbot_entry()
        # リモコンの状態を定期的に書き直すもの。
        self.coordinators: dict[str, SwitchBotCoordinator] = {}

    async def prepare(self) -> None:
        await self._add_remotes()
        # 本物の`switch`の統合が登録したアクションを差し替えるので、リモコンの後に登録する。
        for service in [
            "switch.turn_on",
            "switch.turn_off",
            "fan.turn_on",
            "fan.turn_off",
        ]:
            self.hass.services.async_register(*service.split("."), self._record)

    @core.callback
    def _record(self, call: core.ServiceCall) -> None:
        self.calls.extend(
            (f"{call.domain}.{call.service}", entity_id)
            for entity_id in call.data["entity_id"]
        )

    async def send_command(
        self, device_id: str, command: str, command_type: str
    ) -> None:
        """SwitchBotのクラウドのAPIの代わりに、押されたボタンを記録する。"""
        if command_type != "customize":
            sys.exit(f"ボタンの名前ではない命令です: {command_type}")
        # APIはアプリに表示される名前でも拒否することがあるので、
        # 実際の照明で受け付けられた名前だけを通す。
        if (command, device_id) not in [GOOD_MORNING, DINING_DIM]:
            sys.exit(f"実際の照明で確かめていないボタンです: {device_id} {command}")
        self.calls.append((command, device_id))

    def _add_switchbot_entry(self) -> config_entries.ConfigEntry:
        """SwitchBot Cloudの統合を、アカウントに繋がずに動いていることにする。"""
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
        self.hass.config_entries._entries[entry.entry_id] = entry
        return entry

    async def _add_remotes(self) -> None:
        """統合が作る本物のリモコンのエンティティを用意する。

        状態がどう書き直されるかは、統合の作りで決まるため。
        見分けやすいように、機器のIDはエンティティのIDと同じにする。
        """
        switches: list[tuple[Remote, SwitchBotCoordinator]] = []
        for light in [LIGHT, DINING_LIGHT]:
            remote = Remote(
                deviceId=light, deviceName=light, remoteType="Light", hubDeviceId=""
            )
            self.coordinators[light] = SwitchBotCoordinator(
                self.hass, self.switchbot_entry, self, remote, False
            )
            switches.append((remote, self.coordinators[light]))
            entity_registry.async_get(self.hass).async_get_or_create(
                "switch",
                "switchbot_cloud",
                light,
                suggested_object_id=light.removeprefix("switch."),
                config_entry=self.switchbot_entry,
            )
        self.switchbot_entry.runtime_data = SimpleNamespace(
            api=self, devices=SimpleNamespace(switches=switches)
        )
        # アカウントとHTTPサーバが要る部分は、動いていることにして読み込ませない。
        for component in ["webhook", "switchbot_cloud"]:
            self.hass.config.components.add(component)
        await self.hass.config_entries.async_forward_entry_setups(
            self.switchbot_entry, ["switch"]
        )
        await self.hass.async_block_till_done()

    async def turn_off_remote(self, light: str) -> None:
        """赤外線を送らずに、オフを送った後の状態にする。"""
        entity = self.hass.data[DATA_COMPONENT].get_entity(light)
        entity._attr_is_on = False
        entity.async_write_ha_state()
        await self.hass.async_block_till_done()

    async def expect_remote_state(self, light: str, expected: str) -> None:
        """今の状態だけでなく、統合が定期的に書き直した後の状態も見る。"""
        self.expect_state(light, expected)
        await self.coordinators[light].async_refresh()
        await self.hass.async_block_till_done()
        self.expect_state(light, expected, "定期更新の後に")

    @asynccontextmanager
    async def _expecting(
        self, situation: str, expected: tuple[Call, ...]
    ) -> AsyncGenerator[None]:
        """中でしたことの結果として、過不足なく`expected`の操作が送られることを見る。"""
        for _, target in expected:
            if target not in self.entities:
                sys.exit(f"{target}は宣言されていません")
        self.calls.clear()
        yield
        await self.hass.async_block_till_done()
        if self.calls != list(expected):
            sys.exit(f"{situation}: {self.calls} != {expected}")

    async def write(self, entity_id: str, state: str, *expected: Call) -> None:
        if entity_id not in self.entities:
            sys.exit(f"{entity_id}は宣言されていません")
        async with self._expecting(f"{entity_id}を{state}にした時", expected):
            self.hass.states.async_set(entity_id, state)

    async def write_all(self, entity_ids: list[str], state: str) -> None:
        for entity_id in entity_ids:
            await self.write(entity_id, state)

    async def detect(self, sensor: str, *expected: Call) -> None:
        await self.write(sensor, "off")
        await self.write(sensor, "on", *expected)

    async def advance(self, seconds: float, *expected: Call) -> None:
        """待たずに、その秒数の間に動くはずのタイマーを動かす。"""
        async with self._expecting(f"{seconds}秒経った時", expected):
            for timer in list(self.hass.loop._scheduled):
                remaining = timer.when() - self.hass.loop.time()
                if not timer.cancelled() and remaining <= seconds:
                    timer._run()
                    timer.cancel()

    async def trigger(self, automation_id: str, *expected: Call) -> None:
        """きっかけを待たずに、自動化の条件から先だけを動かす。"""
        entity_id = next(
            state.entity_id
            for state in self.hass.states.async_all("automation")
            if state.attributes["id"] == automation_id
        )
        async with self._expecting(f"{automation_id}を動かした時", expected):
            await self.hass.services.async_call(
                "automation",
                "trigger",
                {"entity_id": entity_id, "skip_condition": False},
                blocking=True,
            )

    def expect_state(self, entity_id: str, expected: str, situation: str = "") -> None:
        state = self.hass.states.get(entity_id)
        if state is None or state.state != expected:
            sys.exit(f"{situation}{entity_id}が{expected}になっていません: {state}")


async def check_ventilation(checker: Checker) -> None:
    await checker.write(PRESENCE, "on")
    await checker.write(CO2, "900")
    await checker.write(CO2, "1001", VENTILATION_ON)
    # 超えている間に何度も送らない。
    await checker.write(CO2, "1200")
    # 途切れて戻った時は、その間に跨いだかもしれないので送り直す。
    await checker.write(CO2, UNAVAILABLE)
    await checker.write(CO2, "1200", VENTILATION_ON)
    await checker.write(CO2, "801")
    await checker.write(CO2, "799", VENTILATION_OFF)

    # 人が居なければ、十分に下がるまで回し続ける。
    await checker.write(PRESENCE, "off")
    await checker.write(CO2, "1001", VENTILATION_ON)
    await checker.write(CO2, "799")
    await checker.write(CO2, "501")
    await checker.write(CO2, "499", VENTILATION_OFF)


async def check_circulator(checker: Checker) -> None:
    await checker.write(DOOR, "off")
    await checker.write(DOOR, "on", CIRCULATOR_ON)
    await checker.write(DOOR, "off", CIRCULATOR_OFF)
    # 途切れて戻っただけでは動かさない。
    for state in ["off", "on"]:
        await checker.write(DOOR, UNAVAILABLE)
        await checker.write(DOOR, state)


async def check_good_morning(checker: Checker) -> None:
    await checker.write(PRESENCE, "off")
    await checker.trigger("good_morning_ncaq")
    await checker.write(PRESENCE, "on")
    await checker.trigger("good_morning_ncaq", GOOD_MORNING)


async def check_dining_presence(checker: Checker) -> None:
    sensors = [*HUB_MOTIONS, DINING_PRESENCE]
    # 明るければ点けない。
    await checker.write_all(HUB_LEVELS, "8")
    await checker.write(DINING_LEVEL, "12")
    for sensor in sensors:
        await checker.detect(sensor)
    # ハブ3の片方だけが暗さを伝えていても点ける。
    for dark, bright in [HUB_LEVELS, reversed(HUB_LEVELS)]:
        await checker.write(bright, "8")
        await checker.write(dark, "3")
        for sensor in sensors:
            await checker.detect(sensor, DINING_FULL)
    # 途切れて戻った時も、人が居て暗ければ点ける。
    for sensor in sensors:
        await checker.write(sensor, UNAVAILABLE)
        await checker.write(sensor, "on", DINING_FULL)
    # 境目の1つ上では点けない。
    for levels, bright_level, dark_level in [
        (HUB_LEVELS, "4", "3"),
        ([DINING_LEVEL], "14", "13"),
    ]:
        await checker.write_all(levels, bright_level)
        await checker.detect(HUB_MOTIONS[0])
        await checker.write_all(levels, dark_level)


async def check_dining_absence(checker: Checker) -> None:
    await checker.write(DINING_PRESENCE, "off")
    await checker.advance(290)
    await checker.advance(301, DINING_DIM)
    # 待っている途中で途切れても、戻ってから数え直して暗くする。
    await checker.write(DINING_PRESENCE, "on", DINING_FULL)
    await checker.write(DINING_PRESENCE, "off")
    await checker.write(DINING_PRESENCE, UNAVAILABLE)
    await checker.advance(301)
    await checker.write(DINING_PRESENCE, "off")
    await checker.advance(301, DINING_DIM)
    # 途中で戻ってきたら暗くしない。
    await checker.write(DINING_PRESENCE, "on", DINING_FULL)
    await checker.detect(DINING_PRESENCE, DINING_FULL)
    await checker.advance(301)


async def check_dining_buttons(checker: Checker) -> None:
    pressed_at = "2026-12-28T12:00:00.000+00:00"
    # 全点灯のボタンでダイニングの照明だけを点けて、自動管理を止める。
    checker.expect_state(PAUSED, "off")
    await checker.write(ALL_LIGHTS_BUTTON, pressed_at, DINING_FULL)
    checker.expect_state(PAUSED, "on")
    await checker.write(DINING_PRESENCE, "off")
    await checker.advance(301)
    await checker.write(DINING_PRESENCE, "on")

    # 自動管理のボタンで元に戻す。
    await checker.write(AUTO_LIGHTING_BUTTON, pressed_at)
    checker.expect_state(PAUSED, "off")
    await checker.detect(DINING_PRESENCE, DINING_FULL)

    # ハブ3が途切れて戻っただけの時は、押されたことにしない。
    await checker.write(ALL_LIGHTS_BUTTON, UNAVAILABLE)
    await checker.write(ALL_LIGHTS_BUTTON, pressed_at)
    checker.expect_state(PAUSED, "off")


async def check_press_state(checker: Checker) -> None:
    """名前で押すボタンで点けた照明の状態が、消えたままにならないことを見る。"""
    await checker.turn_off_remote(LIGHT)
    await checker.expect_remote_state(LIGHT, "off")
    await checker.write(PRESENCE, "on")
    await checker.trigger("good_morning_ncaq", GOOD_MORNING)
    await checker.expect_remote_state(LIGHT, "on")


async def expect_press_error(
    checker: Checker, entity_id: str, expected: type[Exception]
) -> None:
    """リモコンのボタンを押せない時に、黙って何もしないままにならないことを見る。"""
    try:
        await checker.hass.services.async_call(
            "switchbot_remote",
            "press_button",
            {"entity_id": entity_id, "button": "常夜灯"},
            blocking=True,
        )
    except exceptions.HomeAssistantError as error:
        # `ServiceValidationError`は`HomeAssistantError`を継承しているので、型そのものを比べる。
        if type(error) is not expected:
            sys.exit(f"{entity_id}のボタンを押した時: {error!r} != {expected}")
        return
    sys.exit(f"{entity_id}のボタンを押せたことになっています")


class RejectingApi:
    async def send_command(self, *_arguments: str) -> None:
        """APIがボタンの名前を`invalid value`で拒否した時に、ライブラリが投げる例外を投げる。"""
        raise SwitchBotConnectionError


async def check_press_errors(checker: Checker) -> None:
    """SwitchBot Cloudの統合を壊すので、最後に動かす。"""
    # エンティティの名前が変わった時。
    await expect_press_error(
        checker, "switch.unknown", exceptions.ServiceValidationError
    )

    entry = checker.switchbot_entry
    entry._async_set_state(
        checker.hass, config_entries.ConfigEntryState.SETUP_RETRY, None
    )
    await expect_press_error(checker, DINING_LIGHT, exceptions.HomeAssistantError)

    entry._async_set_state(checker.hass, config_entries.ConfigEntryState.LOADED, None)
    entry.runtime_data = SimpleNamespace(api=RejectingApi())
    # 送れなかった時は、点いたことにしない。
    await checker.turn_off_remote(DINING_LIGHT)
    await expect_press_error(checker, DINING_LIGHT, exceptions.HomeAssistantError)
    await checker.expect_remote_state(DINING_LIGHT, "off")


async def main(
    config: dict[str, Any],
    custom_components: list[str],
    switchbot_sources: dict[str, list[str]],
) -> None:
    entities = {
        *switchbot_sources,
        *(source for sources in switchbot_sources.values() for source in sources),
        # 画面で名前を付けたもの。
        LIGHT,
        DINING_LIGHT,
        ALL_LIGHTS_BUTTON,
        AUTO_LIGHTING_BUTTON,
    }
    async with running_home_assistant(config, custom_components) as hass:
        # 設定に誤りのある自動化は、利用不可のエンティティになる。
        states = [state.state for state in hass.states.async_all("automation")]
        if states != ["on"] * len(config["automation"]):
            sys.exit(f"動いていない自動化があります: {states}")

        checker = Checker(hass, entities)
        await checker.prepare()
        checks = [
            check_ventilation,
            check_circulator,
            check_good_morning,
            check_dining_presence,
            check_dining_absence,
            check_dining_buttons,
            check_press_state,
            check_press_errors,
        ]
        for check in checks:
            await check(checker)
        print(f"{len(states)}個の自動化の動きを確かめました")


run(main)
