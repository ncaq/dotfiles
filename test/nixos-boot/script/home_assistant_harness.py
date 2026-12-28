# homeassistantはHome AssistantのPythonの環境にだけあり、
# 型検査の環境(`test/python-pyright.nix`)には無いので、読み込んだものの型が分からない。
# pyright: reportMissingImports=false
# pyright: reportUnknownVariableType=false
# pyright: reportUnknownMemberType=false
# pyright: reportUnknownArgumentType=false
# pyright: reportUnknownParameterType=false
"""設定の一部だけを読み込んだHome Assistantを、テストのプロセスの中で動かす。

`../home-assistant-probe.nix`が`*.probe.py`と同じディレクトリに置く。
"""

import asyncio
import json
import sys
import tempfile
from collections.abc import AsyncGenerator, Callable, Coroutine, Iterable
from contextlib import asynccontextmanager
from pathlib import Path
from typing import Any

from homeassistant import bootstrap, config_entries, core, loader, setup


@asynccontextmanager
async def running_home_assistant(
    config: dict[str, Any], custom_components: Iterable[str] = ()
) -> AsyncGenerator[core.HomeAssistant]:
    """`config`のキーの統合を読み込んで動かす。"""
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
        for component in ["homeassistant", *config]:
            if not await setup.async_setup_component(hass, component, config):
                sys.exit(f"{component}を読み込めません")
        await hass.async_start()
        await hass.async_block_till_done()
        yield hass
        await hass.async_stop(force=True)


def run(main: Callable[..., Coroutine[Any, Any, None]]) -> None:
    """コマンドの引数のJSONを、`main`の引数として渡す。"""
    arguments = json.loads(Path(sys.argv[1]).read_text(encoding="utf-8"))
    asyncio.run(main(**arguments))
