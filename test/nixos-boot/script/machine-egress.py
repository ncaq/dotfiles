import contextlib
import ipaddress
from typing import TypedDict

from test_driver.machine import BaseMachine


class MachineEgress(TypedDict):
    """`local.machineEgress.<name>`の宣言のうち、テストが読むものです。

    `destinations`は、許す宛先のIPv6アドレスだけを並べたものです。
    """

    interface: str
    destinations: list[str]
    internet: bool
    lan: str | None


def ip6_daddrs(rules: list[str]) -> list[ipaddress.IPv6Address]:
    """ルールの行の`ip6 daddr`の直後に書かれたアドレスを値として読みます。

    `ip6 daddr != @private-networks6`のようにアドレスでないものは飛ばします。
    """
    addresses: list[ipaddress.IPv6Address] = []
    for rule in rules:
        tokens = rule.split()
        for i in range(len(tokens) - 2):
            if tokens[i] == "ip6" and tokens[i + 1] == "daddr":
                with contextlib.suppress(ValueError):
                    addresses.append(ipaddress.IPv6Address(tokens[i + 2]))
    return addresses


def test(
    machine: BaseMachine,
    nft: str,
    egress_table: str,
    tailscale_ipv4_range: str,
    machines: list[MachineEgress],
) -> None:
    machine.wait_for_unit("nftables.service")

    egress_forward = machine.succeed(f"{nft} list chain inet {egress_table} forward")
    assert "jump egress" in egress_forward, egress_forward

    # 自宅LANとDNAT後のコンテナは`192.168.0.0/16`に含まれます。
    private_networks = machine.succeed(
        f"{nft} list set inet {egress_table} private-networks"
    )
    for prefix in ["192.168.0.0/16", tailscale_ipv4_range]:
        assert prefix in private_networks, private_networks

    # tailnetと他のコンテナは、ULA全体の`fc00::/7`に含まれます。
    private_networks6 = machine.succeed(
        f"{nft} list set inet {egress_table} private-networks6"
    )
    for prefix in ["fc00::/7", "fe80::/10"]:
        assert prefix in private_networks6, private_networks6

    egress = machine.succeed(f"{nft} list chain inet {egress_table} egress")
    # テーブルとチェインの枠を除いたルールの行だけにします。
    egress_rules = [
        line.strip()
        for line in egress.splitlines()
        if line.strip() and not line.strip().startswith(("table ", "chain ", "}"))
    ]
    assert "drop" in egress_rules[-1].split(), egress

    for declared in machines:
        machine_rules = [
            r for r in egress_rules if f'iifname "{declared["interface"]}"' in r
        ]
        machine_accepts = [r for r in machine_rules if "accept" in r.split()]
        lan = declared["lan"]
        # `internet`はIPv4とIPv6の1つずつで許します。
        # `lan`はIPv4のサブネットを1つ足して、IPv6は`internet`のルールの条件を外すだけです。
        expected_accepts = (
            len(declared["destinations"])
            + (2 if declared["internet"] else 0)
            + (1 if lan is not None else 0)
        )
        assert len(machine_accepts) == expected_accepts, machine_rules
        # 集合名は空白で区切られたトークンとして照合します。
        # 部分文字列で見ると`@private-networks`が`@private-networks6`にも一致します。
        internet4 = any("@private-networks" in r.split() for r in machine_accepts)
        assert internet4 == declared["internet"], machine_rules
        # `lan`を宣言していないマシンのIPv6は、nexthopがルータのものだけを通します。
        # 条件が外れると、自宅LANの機器のグローバルなアドレスへ黙って届くようになります。
        internet6 = [r for r in machine_accepts if "@private-networks6" in r.split()]
        assert (len(internet6) == 1) == declared["internet"], machine_rules
        for rule in internet6:
            assert ("nexthop fe80::/10" in rule) == (lan is None), machine_rules
        lan4 = any(f"ip daddr {lan}" in r for r in machine_accepts)
        assert lan4 == (lan is not None), machine_rules
        assert "drop" in machine_rules[-1].split(), machine_rules
        # マシン同士はIPv6で繋ぐので、`ip daddr`になると宛先へ届かなくなります。
        # 宛先の型は省略しない書き方や大文字も受け付け、nftは省略した小文字で出力するので、
        # 文字列ではなくアドレスの値として比べます。
        machine_daddrs = ip6_daddrs(machine_accepts)
        for destination in declared["destinations"]:
            assert ipaddress.IPv6Address(destination) in machine_daddrs, machine_rules
