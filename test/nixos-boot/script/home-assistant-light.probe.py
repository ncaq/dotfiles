# homeassistantはHome AssistantのPythonの環境にだけあり、
# 型検査の環境(`test/python-pyright.nix`)には無いので、読み込んだものの型が分からない。
# pyright: reportMissingImports=false
# pyright: reportUnknownVariableType=false
# pyright: reportUnknownMemberType=false
# pyright: reportUnknownArgumentType=false
# pyright: reportUnknownParameterType=false
# pyright: reportUntypedFunctionDecorator=false
"""赤外線の照明のライトのエンティティが、元のスイッチと同じ状態になって操作を送るか確かめる。"""

import logging
import sys
from typing import Any

from home_assistant_harness import run, running_home_assistant
from homeassistant import core


def expect(hass: core.HomeAssistant, entity_id: str, expected: str) -> None:
    state = hass.states.get(entity_id)
    if state is None:
        sys.exit(f"{entity_id}がありません")
    if state.state != expected:
        sys.exit(f"{entity_id}: {state.state!r} != {expected!r}")


async def main(template: list[dict[str, Any]], sources: dict[str, str]) -> None:
    logging.basicConfig(format="%(levelname)s [%(name)s] %(message)s")
    calls: list[tuple[str, str, Any]] = []

    @core.callback
    def record(event: core.Event) -> None:
        data = event.data
        calls.append(
            (data["domain"], data["service"], data["service_data"]["entity_id"])
        )

    async def ignore(_call: core.ServiceCall) -> None:
        pass

    async with running_home_assistant({"template": template}) as hass:
        # 本物のスイッチは無いので、送られた操作を受け取るだけのアクションを置く。
        for service in ["turn_on", "turn_off"]:
            if not hass.services.has_service("switch", service):
                hass.services.async_register("switch", service, ignore)
        hass.bus.async_listen("call_service", record)
        for light, source in sources.items():
            # 起動してから一度も操作していない照明は、`unknown`のまま操作できないといけない。
            for state in ["unavailable", "on", "off", "unknown"]:
                hass.states.async_set(source, state)
                await hass.async_block_till_done()
                expect(hass, light, state)
            for service in ["turn_on", "turn_off"]:
                calls.clear()
                await hass.services.async_call(
                    "light", service, {"entity_id": light}, blocking=True
                )
                await hass.async_block_till_done()
                # 先頭は、ライトへの操作そのもの。
                if calls[1:] != [("switch", service, [source])]:
                    sys.exit(f"{light} {service}: {calls}")
            # ダッシュボードのアイコンが使う操作。状態が不明でも1回で点かないといけない。
            for state, service in [
                ("unknown", "turn_on"),
                ("off", "turn_on"),
                ("on", "turn_off"),
            ]:
                hass.states.async_set(source, state)
                await hass.async_block_till_done()
                calls.clear()
                await hass.services.async_call(
                    "homeassistant", "toggle", {"entity_id": light}, blocking=True
                )
                await hass.async_block_till_done()
                sent = [call for call in calls if call[0] == "switch"]
                if sent != [("switch", service, [source])]:
                    sys.exit(f"{light}が{state}の時のtoggle: {calls}")
        print(f"{len(sources)}個の照明を確かめました")


run(main)
