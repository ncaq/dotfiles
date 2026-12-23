from test_driver.machine import BaseMachine


def test(
    machine: BaseMachine,
    nft: str,
    lan_interface: str,
    lan_ipv4_subnet: str,
    ssh_ports: list[str],
) -> None:
    """`ssh_ports`は、sshとmoshが使うTCPのポートです。"""
    machine.wait_for_unit("nftables.service")
    input_allow = machine.succeed(f"{nft} list chain inet nixos-fw input-allow")
    lan_rules = [
        line.strip()
        for line in input_allow.splitlines()
        if f'iifname "{lan_interface}"' in line and "dport" in line
    ]
    assert lan_rules, input_allow
    unrestricted = [r for r in lan_rules if "saddr" not in r.split()]
    assert not unrestricted, unrestricted
    # ssh/moshの許可はtailnet側と同じポートの組から来るので、
    # IPv4のLANのサブネットとIPv6のリンクローカルの両方の形で存在することも見ます。
    for port in ssh_ports:
        assert any(
            f"tcp dport {port}" in r and f"ip saddr {lan_ipv4_subnet}" in r
            for r in lan_rules
        ), lan_rules
        assert any(
            f"tcp dport {port}" in r and "ip6 saddr fe80::/10" in r for r in lan_rules
        ), lan_rules
