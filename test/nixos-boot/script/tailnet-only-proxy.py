import re

from test_driver.machine import BaseMachine


def test(
    machine: BaseMachine,
    nft: str,
    tailscale_interface: str,
    ports: list[str],
) -> None:
    """`ports`は、全てのアドレスで待ち受けてコンテナへ中継するTCPのポートです。"""
    machine.wait_for_unit("nftables.service")
    input_allow = machine.succeed(f"{nft} list chain inet nixos-fw input-allow")
    for port in ports:
        # `tcp dport 445`と、`tcp dport { 22, 445 }`のような集合の両方に一致させます。
        dport = re.compile(rf"dport (\{{[^}}]*\b{port}\b[^}}]*\}}|{port}\b)")
        rules = [
            line.strip() for line in input_allow.splitlines() if dport.search(line)
        ]
        # 許可が1つも無いと、下の検査は何も見ずに通ってしまいます。
        assert rules, (port, input_allow)
        outside = [r for r in rules if f'iifname "{tailscale_interface}"' not in r]
        assert not outside, (port, outside)
