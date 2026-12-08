from typing import TypedDict

from test_driver.machine import BaseMachine


class TapAddress(TypedDict):
    """microVMのTAPに付くはずのIPv6アドレスです。

    `vm`はmicroVMの名前で、`tap`はそのTAPのインタフェースの名前です。
    """

    vm: str
    tap: str
    address: str


def test(
    machine: BaseMachine,
    nft: str,
    masquerade: bool,
    tap_addresses: list[TapAddress],
) -> None:
    """IPv6のmasqueradeと、microVMのTAPのIPv6アドレスを見ます。

    `masquerade`は、ホストがIPv6のNATをする構成かどうかです。
    """
    if masquerade:
        machine.wait_for_unit("nftables.service")
        nat6 = machine.succeed(f"{nft} list table ip6 nixos-nat")
        assert "masquerade" in nat6, nat6

    for expected in tap_addresses:
        machine.wait_for_unit(f"microvm@{expected['vm']}.service")
        machine.wait_until_succeeds(
            f"ip -6 addr show dev {expected['tap']} | grep -qF '{expected['address']}'"
        )
