import ipaddress
import itertools

from nspawn_network import can_connect, network_of
from test_driver.machine import NspawnMachine

# 相手のマシンの、`machine`へ繋がるインタフェースです。
PEER_INTERFACE = "peer"


def address_in(network: str) -> str:
    """`network`の中の、`machine`のアドレスです。"""
    address = ipaddress.ip_network(network)[1]
    # リンクローカルのアドレスには、どのインタフェースから出すかを付けます。
    return f"{address}%{PEER_INTERFACE}" if address.is_link_local else str(address)


def attach(
    machine: NspawnMachine, peer: NspawnMachine, interface: str, networks: list[str]
) -> None:
    """`machine`に各ネットワークの1番目のアドレスを、`peer`に2番目のアドレスを付けます。"""
    machine.succeed(f"ip link set {interface} up")
    peer.succeed(f"ip link set {PEER_INTERFACE} up")
    for network in map(ipaddress.ip_network, networks):
        # IPv6はDADを待たずに使えるようにします。
        nodad = "nodad" if network.version == 6 else ""
        for node, device, address in [
            (machine, interface, network[1]),
            (peer, PEER_INTERFACE, network[2]),
        ]:
            node.succeed(
                f"ip addr add {address}/{network.prefixlen} dev {device} {nodad}"
            )
    # 経路が通じていないと、繋がらないことの確認が何も見ていないことになります。
    for network in networks:
        peer.wait_until_succeeds(f"ping -c 1 -W 1 {address_in(network)}")


def test(
    machine: NspawnMachine,
    lan: NspawnMachine,
    tailnet: NspawnMachine,
    lan_interface: str,
    lan_ssh_networks: list[str],
    lan_global_network: str,
    tailscale_interface: str,
    tailnet_networks: list[str],
    ssh_port: int,
    ports: list[int],
) -> None:
    """`lan_ssh_networks`は、自宅LANのうちsshを許可している送信元のネットワークです。
    `lan_global_network`は、許可していないグローバルなIPv6のネットワークです。
    `ports`は、全てのアドレスで待ち受けてコンテナへ中継するTCPのポートです。
    """
    machine.wait_for_unit("nftables.service")
    machine.wait_for_unit("sockets.target")
    lan_networks = [*lan_ssh_networks, lan_global_network]
    attach(machine, lan, lan_interface, lan_networks)
    attach(machine, tailnet, tailscale_interface, tailnet_networks)

    with network_of(lan):
        # LANからの接続を丸ごと落としているだけではないことの対照です。
        for network in lan_ssh_networks:
            assert can_connect(address_in(network), ssh_port), network
        assert not can_connect(address_in(lan_global_network), ssh_port)

        for port, network in itertools.product(ports, lan_networks):
            assert not can_connect(address_in(network), port), (network, port)

    with network_of(tailnet):
        for port, network in itertools.product(ports, tailnet_networks):
            assert can_connect(address_in(network), port), (network, port)
