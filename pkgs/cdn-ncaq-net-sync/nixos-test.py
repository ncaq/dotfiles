from collections.abc import Callable
from contextlib import AbstractContextManager

from test_driver.machine import BaseMachine


def test(
    machine: BaseMachine,
    subtest: Callable[[str], AbstractContextManager[None]],
    deploy_root: str,
    cdn_root: str,
    staging_user: str,
) -> None:
    # ジョブのワークフローが書き込む先と同じパスを、モジュールの値から引かずに直に書きます。
    # モジュールの側で名前が変わると、ワークフローが書いても同期されなくなるからです。
    deploy_public = f"{deploy_root}/public"
    deploy_stamp = f"{deploy_root}/deployed"

    def as_runner(command: str) -> str:
        return f"runuser -u {staging_user} -- sh -c '{command}'"

    machine.wait_for_unit("multi-user.target")
    machine.wait_for_unit("cdn-ncaq-net-sync.path")

    with subtest("印を更新すると、同期のユーザの所有で写る"):
        machine.succeed(
            as_runner(
                f"mkdir -p {deploy_public}/sub"
                f" && echo nested > {deploy_public}/sub/b.txt"
                f" && touch {deploy_stamp}"
            )
        )
        machine.wait_until_succeeds(f"test -f {cdn_root}/sub/b.txt")
        served = machine.succeed(f"stat -c '%U %a' {cdn_root}/sub/b.txt").strip()
        assert served == "cdn-ncaq-net 644", served
        served_body = machine.succeed(f"cat {cdn_root}/sub/b.txt")
        assert served_body == "nested\n", served_body

    with subtest("ジョブはpublic自体を動かせない"):
        machine.fail(as_runner(f"mv {deploy_public} {deploy_public}.moved"))
        machine.fail(as_runner(f"touch {deploy_root}/new-entry"))
