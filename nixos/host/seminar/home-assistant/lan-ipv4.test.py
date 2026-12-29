import datetime
import socket

from nspawn_network import can_connect, network_of, send_udp
from test_driver.machine import NspawnMachine


def multicast_socket(interface_address: str, port: int = 0) -> socket.socket:
    """`interface_address`のインタフェースからマルチキャストを出すソケットを作ります。

    Home Assistantと同じく、マルチキャストを出すインタフェースをアドレスで選びます。
    """
    sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    sock.setsockopt(
        socket.IPPROTO_IP, socket.IP_MULTICAST_IF, socket.inet_aton(interface_address)
    )
    sock.bind((interface_address, port))
    return sock


def receives(sock: socket.socket) -> bool:
    sock.settimeout(1)
    try:
        sock.recv(1024)
    except TimeoutError:
        return False
    return True


def test(
    hass: NspawnMachine,
    lan: NspawnMachine,
    guest_lan_interface: str,
    lan_address: str,
    peer_address: str,
    ssdp_address: str,
    lan_broadcast: str,
    closed_ports: list[int],
    accepted_table: str,
) -> None:
    """`accepted_table`は、コンテナの中のfirewallが受け入れたものを数えるテーブルです。"""
    hass.start()

    # LANの経路自体が通じていることの対照です。
    lan.wait_until_succeeds(f"ping -c 1 -W 2 {lan_address}")

    with network_of(lan):
        for port in closed_ports:
            assert not can_connect(lan_address, port), port

    def send_mdns() -> None:
        assert send_udp(lan_address, 5353) == "sent"

    def send_ssdp_advertisement() -> None:
        with multicast_socket(peer_address) as sock:
            sock.sendto(b"probe", (ssdp_address, 1900))

    # 機器を見付けるためのmDNSと、機器が自分から流すSSDPの広告は、逆に受け入れます。
    # マルチキャストはグループに参加していないと届かないので、
    # SSDPの広告が届くのは、Home AssistantがLANのインタフェースを使っている時だけです。
    hass.wait_for_unit("home-assistant.service")
    hass.wait_until_succeeds(
        f"ip maddress show dev {guest_lan_interface} | grep --fixed-strings {ssdp_address}",
        timeout=datetime.timedelta(seconds=120),
    )
    for counter, send in {
        "mdns": send_mdns,
        "ssdp-advertisement": send_ssdp_advertisement,
    }.items():
        with network_of(lan):
            send()
        hass.succeed(
            f"nft list counter inet {accepted_table} {counter} | grep 'packets [1-9]'"
        )

    # SSDPの探索への返事は、探索を送ったポートだけが、送ってから10秒の間だけ受け入れます。
    with network_of(hass):
        search = multicast_socket(lan_address)
    with search:
        search_port = search.getsockname()[1]
        with network_of(lan):
            assert send_udp(lan_address, search_port) == "sent"
        assert not receives(search)
        search.sendto(b"probe", (ssdp_address, 1900))
        with network_of(lan):
            assert send_udp(lan_address, search_port) == "sent"
        assert receives(search)

    # Wake-on-LANのブロードキャストも、ホストとのvethではなくLANへ出ます。
    # `255.255.255.255`は、Wake-on-LANの統合の既定の宛先です。
    for destination in [lan_broadcast, "255.255.255.255"]:
        route = hass.succeed(f"ip -4 route get {destination}")
        assert f" dev {guest_lan_interface} " in route, route
