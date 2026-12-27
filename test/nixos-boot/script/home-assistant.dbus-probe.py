# bleakとbluetooth-adaptersはHome AssistantのPythonの環境にだけあり、
# 型検査の環境(`test/python-pyright.nix`)には無いので、読み込んだものの型が分からない。
# pyright: reportMissingImports=false
# pyright: reportUnknownVariableType=false
# pyright: reportUnknownMemberType=false
"""Home Assistantが使う2つのライブラリで、システムバスの認証を通れるか確かめる。

BlueZが居るかは問わない。
"""

import asyncio
import logging
import sys
from typing import override

from bleak.backends.bluezdbus.utils import get_dbus_authenticator
from bluetooth_adapters import get_dbus_managed_objects
from dbus_fast import BusType
from dbus_fast.aio import MessageBus


class Recorder(logging.Handler):
    """警告以上のログを貯める。"""

    def __init__(self) -> None:
        super().__init__(logging.WARNING)
        self.messages: list[str] = []

    @override
    def emit(self, record: logging.LogRecord) -> None:
        self.messages.append(record.getMessage())


async def main() -> None:
    # 認証に失敗すると例外になる。
    bus = await MessageBus(
        bus_type=BusType.SYSTEM, auth=get_dbus_authenticator()
    ).connect()
    bus.disconnect()

    # 認証に失敗しても例外にせず、警告を出して空の結果を返す。
    recorder = Recorder()
    logging.getLogger("bluetooth_adapters").addHandler(recorder)
    await get_dbus_managed_objects()
    if recorder.messages:
        sys.exit("\n".join(recorder.messages))


asyncio.run(main())
