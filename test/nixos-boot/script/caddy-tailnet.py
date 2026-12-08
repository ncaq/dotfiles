from test_driver.machine import BaseMachine


def test(
    machine: BaseMachine,
    nft: str,
    tailscale_interface: str,
    tailscale_ipv6_range: str,
    internal_hosts: list[str],
) -> None:
    """tailnetからホストのCaddyへの許可を見ます。

    `internal_hosts`は、端末が繋ぎに来るvethのホスト側アドレスです。
    """
    machine.wait_for_unit("nftables.service")
    input_allow = machine.succeed(f"{nft} list chain inet nixos-fw input-allow")
    tailnet_rules = [
        line.strip()
        for line in input_allow.splitlines()
        if f'iifname "{tailscale_interface}"' in line
        and f"ip6 saddr {tailscale_ipv6_range}" in line
        and "tcp dport 443" in line
        and "accept" in line.split()
    ]
    # 宛先が複数あると`ip6 daddr { a, b }`の形で並ぶので、区切りのカンマを外して比べる。
    for addr in internal_hosts:
        assert any(addr in r.replace(",", " ").split() for r in tailnet_rules), (
            addr,
            input_allow,
        )
