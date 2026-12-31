from collections.abc import Callable
from contextlib import AbstractContextManager

from nspawn_filesystem import path_in
from test_driver.machine import NspawnMachine


def test(
    machine: NspawnMachine,
    subtest: Callable[[str], AbstractContextManager[None]],
    user: str,
    uid: int,
    base: str,
    expired: str,
) -> None:
    """パッケージのテストをrootとして走らせて、ユニットを通した掃除も確かめます。

    `user`と`uid`は、ゴミ箱の所有者にする一般ユーザです。
    `base`は、ゴミ箱を置くディレクトリです。
    `expired`は、どんな保持日数でも期限切れになる削除日時です。
    """

    def put_entry(runner: str, trash_dir: str, name: str) -> None:
        # `trash-put`が作るのと同じ形で、ゴミ箱へ期限切れのエントリを1つ置きます。
        machine.succeed(
            f"{runner} mkdir -p {trash_dir}/info {trash_dir}/files",
            f"{runner} touch {trash_dir}/files/{name}",
            f"printf '[Trash Info]\\nPath={name}\\nDeletionDate={expired}\\n'"
            f" | {runner} tee {trash_dir}/info/{name}.trashinfo",
        )

    as_user = f"runuser -u {user} --"
    as_root = ""
    user_trash = f".Trash-{uid}"

    machine.wait_for_unit("multi-user.target")

    with subtest("rootでないと確かめられないパッケージのテスト"):
        print(machine.succeed("trash-empty-stray-test --require-root 2>&1"))

    with subtest("ユニットの権限の絞り込みの中でも、所有者の権限で掃除できる"):
        put_entry(as_user, f"{base}/expired/{user_trash}", "old")
        machine.succeed(f"{as_user} mkdir -p {base}/root-owned")
        put_entry(as_root, f"{base}/root-owned/.Trash-0", "old")
        # 一般ユーザのゴミ箱の中に、rootにしか消せない中身を持つエントリを置きます。
        guarded = f"{base}/guarded/{user_trash}"
        machine.succeed(
            f"{as_user} mkdir -p {guarded}/info {guarded}/files",
            f"printf '[Trash Info]\\nPath=old\\nDeletionDate={expired}\\n'"
            f" | {as_user} tee {guarded}/info/old.trashinfo",
        )
        kept = path_in(machine, f"{guarded}/files/old/kept")
        kept.parent.mkdir()
        kept.touch()

        # 絞り込みが強すぎてuidを変えられなければ、ユニットが失敗します。
        machine.succeed("systemctl start trash-empty-stray.service")

        for emptied in [f"{base}/expired/{user_trash}", f"{base}/root-owned/.Trash-0"]:
            assert not path_in(machine, emptied).exists(), emptied
        # ユニットを通しても権限が落ちていれば、rootにしか消せない中身は残ります。
        assert kept.exists()
