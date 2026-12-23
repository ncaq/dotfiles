import json

from test_driver.machine import BaseMachine


def test(
    machine: BaseMachine,
    nft: str,
    ip: str,
    udp_probe: str,
    sleep: str,
    unit: str,
    nft_set: str,
    family: str,
    table: str,
    users_set: str,
    dropped: str,
    accepted: str,
    accepted_route: str,
) -> None:
    """`nft_set`は本体の`NFTSet`の値で、`family`と`table`と`users_set`はそれを分けたものです。
    `dropped`は本体から送れないはずの宛先で、`accepted`は送れるはずの宛先です。
    `accepted_route`は、`accepted`へ送るためにテストVMの中で`lo`へ足す経路です。
    """
    machine.wait_for_unit("nftables.service")

    # systemdが受け付けなかった`NFTSet`は、警告だけ出して空になります。
    # `systemctl show`はこのプロパティを`[unprintable]`としか出さないので、
    # D-Busのプロパティを直接読みます。
    # ユニットのオブジェクトのパスは、英数字以外を`_`と16進数の2桁に置き換えた名前です。
    escaped = "".join(c if c.isalnum() else f"_{ord(c):02x}" for c in unit)
    accepted_nft_set = json.loads(
        machine.succeed(
            "busctl --json=short get-property org.freedesktop.systemd1"
            f" /org/freedesktop/systemd1/unit/{escaped}"
            " org.freedesktop.systemd1.Service NFTSet"
        )
    )["data"]
    # 要素は、出どころと集合の型と、テーブルと集合の名前です。
    assert [entry[2:] for entry in accepted_nft_set] == [[table, users_set]], (
        accepted_nft_set
    )

    list_users = f"{nft} list set {family} {table} {users_set}"
    properties = f"--property=DynamicUser=yes --property=NFTSet={nft_set}"

    # 実行中は集合にUIDが入り、止めると外れることを見ます。
    # 本体そのものはGitHubへ繋ぐので、ネットワークに繋がっていないテストVMでは起動しません。
    # 本体と同じ`NFTSet`と`DynamicUser`を持つユニットで代わりに見ます。
    probe_unit = "nix-gc-root-bullet-egress-probe.service"
    machine.succeed(f"systemd-run --unit={probe_unit} {properties} {sleep} infinity")
    machine.wait_for_unit(probe_unit)
    running = machine.succeed(list_users)
    assert "elements" in running, running
    machine.succeed(f"systemctl stop {probe_unit}")
    stopped = machine.succeed(list_users)
    assert "elements" not in stopped, stopped

    machine.succeed(f"{ip} route replace {accepted_route} dev lo")

    def expect(address: str, port: int, expected: str) -> None:
        # 本体と同じ`NFTSet`を持つユニットの中から送ります。
        result = machine.succeed(
            f"systemd-run --wait --pipe --quiet {properties} {udp_probe} {address} {port}"
        ).strip()
        if result == expected:
            return
        _, rules = machine.execute(f"{nft} list table {family} {table} 2>&1")
        raise AssertionError((address, result, expected, rules))

    expect(dropped, 9, "EPERM")
    expect(accepted, 9, "sent")
    machine.wait_for_unit("systemd-resolved.service")
    expect("127.0.0.53", 53, "sent")
