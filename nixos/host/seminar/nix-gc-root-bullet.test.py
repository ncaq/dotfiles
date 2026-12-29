from nspawn_network import network_of, send_udp
from test_driver.machine import NspawnMachine


def test(machine: NspawnMachine, unit: str) -> None:
    def send_as(uid: int) -> str:
        """ホスト自身へ送った結果です。絞られたUIDからは送れません。"""
        with network_of(machine, uid):
            return send_udp("127.0.0.1", 9)

    machine.wait_for_unit("nftables.service")
    machine.succeed(f"systemctl start {unit}")
    machine.wait_for_unit(unit)
    # 動いている本体と同じUIDから送ります。
    uid = int(machine.get_unit_property(unit, "UID"))
    result = send_as(uid)
    assert result == "EPERM", (uid, result, machine.succeed("nft list ruleset"))

    # 止まると集合から外れるので、同じUIDを次に使う他のユニットは絞られません。
    machine.succeed(f"systemctl stop {unit}")
    result = send_as(uid)
    assert result == "sent", (uid, result, machine.succeed("nft list ruleset"))
