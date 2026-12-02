"""`merge-gguf-nextn`コマンドの入口を検査する。"""

from pathlib import Path

import pytest
from merge_gguf_nextn import cli
from merge_gguf_nextn.merge import MergeError

ARGV = ("a.gguf", "b.gguf", "c.gguf")


def test_passes_main_draft_output_in_order(monkeypatch: pytest.MonkeyPatch) -> None:
    # `builder.nix`は位置引数で呼ぶので、順番を固定する。
    calls: list[tuple[Path, Path, Path]] = []

    def fake_merge(main: Path, draft: Path, output: Path) -> None:
        calls.append((main, draft, output))

    monkeypatch.setattr(cli, "merge", fake_merge)
    assert cli.main(ARGV) == 0
    assert calls == [(Path("a.gguf"), Path("b.gguf"), Path("c.gguf"))]


def test_reads_sys_argv_by_default(monkeypatch: pytest.MonkeyPatch) -> None:
    # インストールされたコマンドは引数を渡さずに`main`を呼ぶ。
    calls: list[tuple[Path, Path, Path]] = []

    def fake_merge(main: Path, draft: Path, output: Path) -> None:
        calls.append((main, draft, output))

    monkeypatch.setattr(cli, "merge", fake_merge)
    monkeypatch.setattr("sys.argv", ["merge-gguf-nextn", *ARGV])
    assert cli.main() == 0
    assert calls == [(Path("a.gguf"), Path("b.gguf"), Path("c.gguf"))]


def test_reports_merge_error_and_returns_1(
    monkeypatch: pytest.MonkeyPatch, capsys: pytest.CaptureFixture[str]
) -> None:
    def fake_merge(main: Path, draft: Path, output: Path) -> None:
        raise MergeError("噛み合いません")

    monkeypatch.setattr(cli, "merge", fake_merge)
    assert cli.main(ARGV) == 1
    assert capsys.readouterr().err == "merge-gguf-nextn: 噛み合いません\n"
