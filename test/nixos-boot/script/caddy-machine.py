from test_driver.machine import BaseMachine


def test(
    machine: BaseMachine, nft: str, ss: str, destinations: dict[str, list[str]]
) -> None:
    """`destinations`は、マシンのインタフェースから、
    そのマシンが名前を向けているアドレスのリストへの対応です。
    """
    machine.wait_for_unit("nftables.service")
    input_allow = machine.succeed(f"{nft} list chain inet nixos-fw input-allow")
    https_rules = [
        line.strip()
        for line in input_allow.splitlines()
        if "tcp dport 443" in line and "accept" in line.split()
    ]
    for interface, addresses in destinations.items():
        interface_rules = [r for r in https_rules if f'iifname "{interface}"' in r]
        assert interface_rules, (interface, input_allow)
        # 宛先が複数あると`ip6 daddr { a, b }`の形で並ぶので、区切りのカンマを外して比べる。
        for address in addresses:
            assert any(
                address in r.replace(",", " ").split() for r in interface_rules
            ), (
                address,
                interface_rules,
            )
        # インタフェースだけの許可になっても名前の先へは届き続けるので、
        # CIのジョブからホストの他のアドレスの443へ届くようになったことには気付けません。
        unrestricted = [r for r in interface_rules if "daddr" not in r.split()]
        assert not unrestricted, unrestricted

    # テストVMではランナのコンテナもniks3のコンテナも秘密情報が無くて起動しませんが、
    # Caddyは未割当のアドレスにも待ち受けるので、インタフェースが無くても検査できます。
    machine.wait_for_unit("caddy.service")
    for addresses in destinations.values():
        for address in addresses:
            machine.wait_until_succeeds(
                f"{ss} --no-header --listening --tcp --numeric 'src [{address}]:443'"
                " | grep --quiet ."
            )
