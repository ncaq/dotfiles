from nspawn_network import network_of, send_udp
from test_driver.machine import NspawnMachine


def test(
    machine: NspawnMachine, unit: str, family: str, table: str, users_set: str
) -> None:
    """`family`と`table`と`users_set`は、本体のUIDが入るはずの集合です。"""
    machine.wait_for_unit("nftables.service")
    machine.wait_for_unit("systemd-resolved.service")
    # `198.51.100.0/24`は文書用の、プライベートでない範囲です。
    machine.succeed("ip route add 198.51.100.0/24 dev lo")

    # 実行中は集合にUIDが入り、止めると外れることを見ます。
    # systemdが`NFTSet`を受け付けなかった時も、集合は空のままになります。
    list_users = f"nft list set {family} {table} {users_set}"
    machine.succeed(f"systemctl start {unit}")
    machine.wait_for_unit(unit)
    running = machine.succeed(list_users)
    assert "elements" in running, running

    # 動いている本体と同じUIDから送ります。
    uid = int(machine.get_unit_property(unit, "UID"))
    for address, port, expected in [
        ("127.0.0.1", 9, "EPERM"),
        ("198.51.100.1", 9, "sent"),
        ("127.0.0.53", 53, "sent"),
    ]:
        with network_of(machine, uid):
            result = send_udp(address, port)
        assert result == expected, (
            address,
            result,
            machine.succeed("nft list ruleset"),
        )

    machine.succeed(f"systemctl stop {unit}")
    stopped = machine.succeed(list_users)
    assert "elements" not in stopped, stopped
