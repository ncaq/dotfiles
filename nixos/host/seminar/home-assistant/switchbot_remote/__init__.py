# homeassistantはHome AssistantのPythonの環境にだけあり、
# 型検査の環境(`test/python-pyright.nix`)には無いので、読み込んだものの型が分からない。
# pyright: reportMissingImports=false
# pyright: reportUnknownVariableType=false
# pyright: reportUnknownMemberType=false
# pyright: reportUnknownArgumentType=false
# pyright: reportUnknownParameterType=false
"""SwitchBotに登録した赤外線のリモコンのボタンを、名前を指定して押すアクション。"""

import probatio
from homeassistant.config_entries import ConfigEntryState
from homeassistant.const import ATTR_ENTITY_ID
from homeassistant.core import HomeAssistant, ServiceCall
from homeassistant.exceptions import HomeAssistantError, ServiceValidationError
from homeassistant.helpers import config_validation as cv
from homeassistant.helpers import entity_registry as er
from homeassistant.helpers.typing import ConfigType
from switchbot_api import SwitchBotError

DOMAIN = "switchbot_remote"
SWITCHBOT_CLOUD = "switchbot_cloud"
ATTR_BUTTON = "button"

CONFIG_SCHEMA = cv.empty_config_schema(DOMAIN)


async def async_setup(hass: HomeAssistant, config: ConfigType) -> bool:
    async def press_button(call: ServiceCall) -> None:
        button = call.data[ATTR_BUTTON]
        for entity_id in call.data[ATTR_ENTITY_ID]:
            entity = er.async_get(hass).async_get(entity_id)
            if entity is None or entity.platform != SWITCHBOT_CLOUD:
                raise ServiceValidationError(
                    f"{entity_id}はSwitchBot Cloudのエンティティではありません"
                )
            entry = hass.config_entries.async_get_entry(entity.config_entry_id)
            if entry is None or entry.state is not ConfigEntryState.LOADED:
                raise HomeAssistantError("SwitchBot Cloudの統合が動いていません")
            # リモコンのエンティティの`unique_id`は、SwitchBotの機器のIDそのもの。
            # APIが知らない名前は`invalid value`で拒否される。
            # アプリに表示される名前でも、拒否されるものがある。
            try:
                await entry.runtime_data.api.send_command(
                    entity.unique_id, button, "customize"
                )
            except SwitchBotError as error:
                raise HomeAssistantError(
                    f"{entity_id}の「{button}」を送れませんでした: {error!r}"
                ) from error

    hass.services.async_register(
        DOMAIN,
        "press_button",
        press_button,
        schema=probatio.Schema(
            {
                probatio.Required(ATTR_ENTITY_ID): cv.entity_ids,
                probatio.Required(ATTR_BUTTON): cv.string,
            }
        ),
    )
    return True
