from nspawn_network import network_of, send_udp
from test_driver.machine import NspawnMachine

# ビルドのプロセスの代わりに使うUIDです。
# 実機でビルドに使うUIDは、テストのマシンのユーザ名前空間には割り当てられていません。
BUILD_UID = 2000

# 経路が無い宛先は、ルールに届く前に`ENETUNREACH`で失敗します。
# テストのマシンは外に繋がっていないので、確かめる宛先への経路を足します。
ROUTES = [
    "192.168.250.0/24 dev lo",
    "198.51.100.0/24 dev lo",
    "fd00:dead:beef::/64 dev lo",
    # 同じリンクにあるグローバルなIPv6アドレスは、nexthopがその宛先自身になるので、
    # `lo`への経路でも、自宅LANの機器を落とすルールに当たります。
    "2001:db8:250::/64 dev lo",
    "224.0.0.0/4 dev lo",
    "255.255.255.255/32 dev lo",
    # インターネット宛のIPv6は、nexthopがルータのリンクローカルアドレスになります。
    # ルールはoutputのフックで近隣探索より前なので、ルータが居なくても結果は変わりません。
    "2001:db8:ffff::/64 via fe80::1 dev eth1",
]

# ビルドのUIDから送れないはずの宛先です。
DROPPED = {
    "host itself": "127.0.0.1",
    "private network": "192.168.250.1",
    "unique local address": "fd00:dead:beef::1",
    "global IPv6 address on the same link": "2001:db8:250::1",
    # マルチキャストとブロードキャストは、ルータを越えずに自宅LANのセグメントへ届きます。
    # ホスト自身のアドレスでもプライベートな範囲でもないので、
    # 宛先の種類が`broadcast`か`multicast`であることで落とします。
    "mDNS multicast": "224.0.0.251",
    "SSDP multicast": "239.255.255.250",
    "limited broadcast": "255.255.255.255",
}

# ビルドのUIDからも送れるはずの宛先です。
ACCEPTED = {
    # `198.51.100.0/24`は文書用の、プライベートでない範囲です。
    "internet": ("198.51.100.1", 9),
    # IPv6を基本にしているので、IPv6が丸ごと落ちると取得のほとんどが止まります。
    "internet (IPv6)": ("2001:db8:ffff::1", 9),
    # スタブが塞がると、fixed-output derivationが名前を引けなくなります。
    "systemd-resolved stub": ("127.0.0.53", 53),
}


def test(machine: NspawnMachine) -> None:
    machine.wait_for_unit("nftables.service")
    machine.wait_for_unit("systemd-resolved.service")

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

    start_id = nix_setting("start-id")
    build_uids = f"{start_id}-{start_id + nix_setting('id-count') - 1}"
    build_users = "inet nix-build-egress build-users"
    listed = machine.succeed(f"nft list set {build_users}")
    assert f"{{ {build_uids} }}" in listed, (build_uids, listed)
    machine.succeed(f"nft add element {build_users} '{{ {BUILD_UID} }}'")

    for route in ROUTES:
        machine.succeed(f"ip route add {route}")

    def expect(name: str, uid: int, address: str, port: int, expected: str) -> None:
        with network_of(machine, uid):
            result = send_udp(address, port)
        if result == expected:
            return
        # 失敗した時に、どのルールが落としたかと、宛先への経路を読めるようにします。
        # 経路が無い宛先では`ip route get`自体が失敗するので、
        # 失敗しても例外を投げない`execute`で読んで、結果を必ずメッセージに出します。
        _, rules = machine.execute("nft list ruleset 2>&1")
        _, route = machine.execute(f"ip route get {address} 2>&1")
        raise AssertionError((name, uid, address, result, expected, rules, route))

    for name, address in DROPPED.items():
        expect(name, BUILD_UID, address, 9, "EPERM")
        # rootからは送れることで、UIDで絞っていることを確かめます。
        expect(name, 0, address, 9, "sent")

    for name, (address, port) in ACCEPTED.items():
        expect(name, BUILD_UID, address, port, "sent")
