from nspawn_network import network_of, send_udp
from test_driver.machine import NspawnMachine


def test(
    machine: NspawnMachine,
    build_uid: int,
    real_uids: dict[str, int],
    routes: list[str],
    dropped: list[str],
    accepted: list[str],
) -> None:
    """`build_uid`は、テストのマシンでビルドのプロセスの代わりに使うUIDです。
    `real_uids`は、実機で絞っているUIDの範囲の両端です。
    `dropped`はビルドのUIDから送れないはずの宛先で、`accepted`は送れるはずの宛先です。
    """
    machine.wait_for_unit("nftables.service")

    # 絞っているUIDの範囲はNixの既定値を写しているので、
    # Nixが既定値を変えると何にも一致しなくなります。
    def nix_setting(name: str) -> int:
        # 名前を指定すると、値だけの1行を出します。
        return int(
            machine.succeed(
                "nix --extra-experimental-features 'nix-command auto-allocate-uids'"
                f" config show {name}"
            )
        )

    first = nix_setting("start-id")
    nix_uids = {"first": first, "last": first + nix_setting("id-count") - 1}
    assert nix_uids == real_uids, nix_uids

    # 経路が無い宛先は、ルールに届く前に`ENETUNREACH`で失敗します。
    # テストのマシンは外に繋がっていないので、確かめる宛先への経路を`lo`へ足します。
    # 同じリンクにあるグローバルなIPv6アドレスは、nexthopがその宛先自身になるので、
    # `lo`への経路でも、自宅LANの機器を落とすルールに当たります。
    for route in routes:
        machine.succeed(f"ip route add {route} dev lo")

    # インターネット宛のIPv6は、nexthopがルータのリンクローカルアドレスになります。
    # ルールはoutputのフックで近隣探索より前なので、ルータが居なくても結果は変わりません。
    machine.succeed("ip -6 route add 2001:db8:ffff::/64 via fe80::1 dev eth1")

    def expect(uid: int, address: str, expected: str, port: int = 9) -> None:
        with network_of(machine, uid):
            result = send_udp(address, port)
        if result == expected:
            return
        # 失敗した時に、どのルールが落としたかと、宛先への経路を読めるようにします。
        # 経路が無い宛先では`ip route get`自体が失敗するので、
        # 失敗しても例外を投げない`execute`で読んで、結果を必ずメッセージに出します。
        _, rules = machine.execute("nft list ruleset 2>&1")
        _, route = machine.execute(f"ip route get {address} 2>&1")
        raise AssertionError((uid, address, result, expected, rules, route))

    for address in dropped:
        expect(build_uid, address, "EPERM")
        # rootからは送れることで、UIDで絞っていることを確かめます。
        expect(0, address, "sent")

    for address in accepted:
        expect(build_uid, address, "sent")

    # スタブが塞がると、fixed-output derivationが名前を引けなくなります。
    machine.wait_for_unit("systemd-resolved.service")
    expect(build_uid, "127.0.0.53", "sent", port=53)
