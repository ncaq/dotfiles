# homeassistantはHome AssistantのPythonの環境にだけあり、
# 型検査の環境(`test/python-pyright.nix`)には無いので、読み込んだものの型が分からない。
# pyright: reportMissingImports=false
# pyright: reportUnknownVariableType=false
# pyright: reportUnknownMemberType=false
# pyright: reportUnknownArgumentType=false
# pyright: reportUnknownParameterType=false
"""SwitchBotに登録した赤外線のリモコンのボタンを、名前を指定して押すアクション。"""

import probatio
from homeassistant.components.switch import DATA_COMPONENT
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

PRESS_BUTTON_SCHEMA = probatio.Schema(
    {
        probatio.Required(ATTR_ENTITY_ID): cv.entity_ids,
        probatio.Required(ATTR_BUTTON): cv.string,
    }
)


async def press_button(hass: HomeAssistant, entity_id: str, button: str) -> None:
    entity = er.async_get(hass).async_get(entity_id)
    if entity is None or entity.platform != SWITCHBOT_CLOUD:
        raise ServiceValidationError(
            f"{entity_id}はSwitchBot Cloudのエンティティではありません"
        )
    entry = hass.config_entries.async_get_entry(entity.config_entry_id)
    if entry is None or entry.state is not ConfigEntryState.LOADED:
        raise HomeAssistantError("SwitchBot Cloudの統合が動いていません")
    try:
        # リモコンのエンティティの`unique_id`は、SwitchBotの機器のIDそのもの。
        await entry.runtime_data.api.send_command(entity.unique_id, button, "customize")
    except SwitchBotError as error:
        # APIが知らない名前は`invalid value`で拒否される。
        # アプリに表示される名前でも、拒否されるものがある。
        raise HomeAssistantError(
            f"{entity_id}の「{button}」を送れませんでした: {error!r}"
        ) from error
    # 上流の統合が状態を変えるのは、オンとオフを送った時だけ。
    # ボタンで点けてもオフのままだと、次に消そうとした時に点ける命令が送られる。
    # 消すのはどのリモコンでも`switch.turn_off`で出来るので、名前のボタンは点けるものとして扱う。
    #
    # 上流はリモコンでも定期的に、エンティティが内部に持つ値で状態を書き直す。
    # `hass.states`に書くだけではその時に戻るので、
    # 上流がオンを送った後と同じように内部の値を変える。
    if (switch := hass.data[DATA_COMPONENT].get_entity(entity_id)) is not None:
        switch._attr_is_on = True
        switch.async_write_ha_state()


async def async_setup(hass: HomeAssistant, _config: ConfigType) -> bool:
    async def handle_press_button(call: ServiceCall) -> None:
        for entity_id in call.data[ATTR_ENTITY_ID]:
            await press_button(hass, entity_id, call.data[ATTR_BUTTON])

    hass.services.async_register(
        DOMAIN, "press_button", handle_press_button, schema=PRESS_BUTTON_SCHEMA
    )
    return True
