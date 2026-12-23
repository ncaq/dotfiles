from test_driver.machine import BaseMachine


def test(
    machine: BaseMachine,
    nft: str,
    ip: str,
    setpriv: str,
    udp_probe: str,
    build_table: str,
    first_uid: int,
    last_uid: int,
    routes: list[str],
    dropped: list[str],
    accepted: list[str],
) -> None:
    """`udp_probe`は、`build-egress.udp-probe.py`のコマンドです。
    `first_uid`と`last_uid`は、絞っているUIDの範囲の両端です。
    `dropped`はビルドのUIDから送れないはずの宛先で、`accepted`は送れるはずの宛先です。
    """
    machine.wait_for_unit("nftables.service")

    def nix_setting(name: str) -> int:
        # 名前を指定すると、値だけの1行を出します。
        return int(machine.succeed(f"nix config show {name}").strip())

    # 絞っているUIDの範囲はNixの既定値を写しているので、
    # Nixが既定値を変えると何にも一致しなくなります。
    start_id = nix_setting("start-id")
    id_count = nix_setting("id-count")
    assert start_id == first_uid, start_id
    assert start_id + id_count - 1 == last_uid, (start_id, id_count)
    build_output = machine.succeed(f"{nft} list chain inet {build_table} output")
    assert f"skuid {first_uid}-{last_uid} jump build" in build_output, build_output

    # 経路が無い宛先は、ルールに届く前に`ENETUNREACH`で失敗します。
    # テストVMはネットワークに繋がっていないので、確かめる宛先への経路を`lo`へ足します。
    # 同じリンクにあるグローバルなIPv6アドレスは、nexthopがその宛先自身になるので、
    # `lo`への経路でも、自宅LANの機器を落とすルールに当たります。
    for route in routes:
        machine.succeed(f"{ip} route add {route} dev lo")

    # インターネット宛のIPv6は、nexthopがルータのリンクローカルアドレスになります。
    # `dummy`のインタフェースにルータ越しの経路を足して、同じ形にします。
    # 送信元に使えるグローバルなアドレスも要ります。
    # ルールはoutputのフックで近隣探索より前なので、ルータが居なくても結果は変わりません。
    # `2001:db8:1::/64`は、NixOSのテストがテストVM自身へ割り当てる範囲なので避けます。
    machine.succeed(
        f"{ip} link add egress-probe type dummy",
        f"{ip} link set egress-probe up",
        f"{ip} -6 address add 2001:db8:fffe::1/64 dev egress-probe nodad",
        f"{ip} -6 route add 2001:db8:ffff::/64 via fe80::1 dev egress-probe",
    )

    as_build_user = f"{setpriv} --reuid={first_uid} --regid={first_uid} --clear-groups"

    # outputのフックで落ちたUDPは送信が`EPERM`で失敗するので、
    # 届く相手が居なくても見分けられます。
    def probe(prefix: str, address: str, port: int) -> str:
        return machine.succeed(f"{prefix} {udp_probe} {address} {port}").strip()

    def expect(prefix: str, address: str, expected: str, port: int = 9) -> None:
        result = probe(prefix, address, port)
        if result == expected:
            return
        # 失敗した時に、どのルールが落としたかと、宛先への経路を読めるようにします。
        # 経路が無い宛先では`ip route get`自体が失敗するので、
        # 失敗しても例外を投げない`execute`で読んで、結果を必ずメッセージに出します。
        _, rules = machine.execute(f"{nft} list chain inet {build_table} build 2>&1")
        _, route = machine.execute(f"{ip} route get {address} 2>&1")
        raise AssertionError((address, result, expected, rules, route))

    for address in dropped:
        expect(as_build_user, address, "EPERM")
        # rootからは送れることで、UIDで絞っていることを確かめます。
        expect("", address, "sent")

    for address in accepted:
        expect(as_build_user, address, "sent")

    # スタブが塞がると、fixed-output derivationが名前を引けなくなります。
    machine.wait_for_unit("systemd-resolved.service")
    expect(as_build_user, "127.0.0.53", "sent", port=53)
