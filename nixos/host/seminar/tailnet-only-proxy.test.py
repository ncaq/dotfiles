import ipaddress
import itertools
from concurrent.futures import ThreadPoolExecutor

from nspawn_network import can_connect, network_of
from test_driver.machine import NspawnMachine

# 相手のマシンの、`machine`へ繋がるインタフェースです。
PEER_INTERFACE = "peer"
# 自宅LANのグローバルIPv6の代わりの、ドキュメント用のネットワークです。
# LANからでも、どこからでも届くアドレスへの接続は許可していません。
LAN_GLOBAL_NETWORK = "2001:db8:10::/64"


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


def is_rejected(address: str, port: int) -> bool:
    """ファイアウォールに、時間切れを待たずにすぐ拒否されるかを返します。

    どのポートも必ず待ち受けているので、拒否するのはファイアウォールだけです。
    """
    try:
        can_connect(address, port)
    except ConnectionRefusedError:
        return True
    return False


def test(
    machine: NspawnMachine,
    lan: NspawnMachine,
    tailnet: NspawnMachine,
    lan_interface: str,
    lan_allowed_networks: list[str],
    tailscale_interface: str,
    tailnet_networks: list[str],
    lan_ports: list[int],
    rejected_ports: list[int],
    tailnet_only_ports: list[int],
) -> None:
    """`lan_allowed_networks`は、自宅LANのうち`lan_ports`への接続を許可している送信元のネットワークです。
    `rejected_ports`は、`lan_ports`のうち、許可していない送信元からの接続をすぐに拒否するものです。
    `tailnet_only_ports`は、LANからは繋がらず、tailnetから繋がるTCPのポートです。
    """
    # 1つずつ待たずに済むように、先に全て起動し始めます。
    for node in [machine, lan, tailnet]:
        node.start()
    machine.wait_for_unit("nftables.service")
    machine.wait_for_unit("sockets.target")
    lan_networks = [*lan_allowed_networks, LAN_GLOBAL_NETWORK]
    attach(machine, lan, lan_interface, lan_networks)
    attach(machine, tailnet, tailscale_interface, tailnet_networks)

    with network_of(lan):
        # LANからの接続を丸ごと落としているだけではないことの対照です。
        for network, port in itertools.product(lan_allowed_networks, lan_ports):
            assert can_connect(address_in(network), port), (network, port)

        # 黙って落とすと、グローバルIPv6を先に試すクライアントが時間切れまで待たされます。
        for port in rejected_ports:
            assert is_rejected(address_in(LAN_GLOBAL_NETWORK), port), port

        # 時間切れを待つので同時に繋ぎます。作ったスレッドも同じ名前空間に入ります。
        dropped_ports = [port for port in lan_ports if port not in rejected_ports]
        blocked = [
            *itertools.product([LAN_GLOBAL_NETWORK], dropped_ports),
            *itertools.product(lan_networks, tailnet_only_ports),
        ]
        with ThreadPoolExecutor(max_workers=len(blocked)) as pool:
            attempts = {
                (network, port): pool.submit(can_connect, address_in(network), port)
                for network, port in blocked
            }
        for attempt, connected in attempts.items():
            assert not connected.result(), attempt

    with network_of(tailnet):
        for port, network in itertools.product(tailnet_only_ports, tailnet_networks):
            assert can_connect(address_in(network), port), (network, port)
