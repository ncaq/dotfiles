import datetime
import fcntl
import socket
import struct
import time

from nspawn_network import network_of
from test_driver.machine import NspawnMachine

SIOCGIFHWADDR = 0x8927
# 機器が見付かるまで待つ時間です。
TIMEOUT = datetime.timedelta(seconds=180)


def send_dhcp_request(interface: str, source: str, address: str, hostname: str) -> None:
    """機器がLANに繋がった時に流す、DHCPREQUESTのブロードキャストを1つ送ります。

    `source`は送り出すインタフェースのアドレスで、
    `address`と`hostname`は、求めるアドレスと名乗るホスト名です。
    """
    with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as sock:
        device = interface.encode()
        reply = fcntl.ioctl(sock, SIOCGIFHWADDR, struct.pack("256s", device))
        mac = reply[18:24]
        sock.setsockopt(socket.SOL_SOCKET, socket.SO_BROADCAST, 1)
        sock.setsockopt(socket.SOL_SOCKET, socket.SO_BINDTODEVICE, device)
        sock.bind((source, 68))
        name = hostname.encode()
        packet = b"".join(
            [
                # op, htype, hlen, hops, xid, secs, flags
                struct.pack("!BBBBIHH", 1, 1, 6, 0, 1, 0, 0),
                # ciaddr, yiaddr, siaddr, giaddr
                bytes(16),
                # chaddr, sname, file
                struct.pack("16s64s128s", mac, b"", b""),
                # マジッククッキー
                bytes([99, 130, 83, 99]),
                # メッセージの種類が3のDHCPREQUEST
                bytes([53, 1, 3]),
                bytes([50, 4]) + socket.inet_aton(address),
                bytes([12, len(name)]) + name,
                bytes([255]),
            ]
        )
        sock.sendto(packet, ("255.255.255.255", 67))


def find_discovered(address: str, hostname: str) -> str:
    """Home Assistantが機器を見付けた記録を探すコマンドです。無ければ失敗します。"""
    return (
        "journalctl --boot --unit=home-assistant"
        f" --grep='Processing updated address data for {address}: .* hostname={hostname}$'"
    )


def test(
    hass: NspawnMachine,
    lan: NspawnMachine,
    peer_interface: str,
    gateway_address: str,
    ptr_address: str,
    ptr_hostname: str,
    dhcp_address: str,
) -> None:
    """`peer_interface`は、`lan`のマシンの、自宅LANに居るインタフェースです。"""
    # ARPとPTRで探すのは、起動し終えた時と、その後の1時間ごとです。
    # 1回目で見付かるように、ルータの代わりを先に動かします。
    lan.wait_for_unit("dnsmasq.service")
    # 実機ではルータは既にARPの表に載っています。
    # 載っていないと、探す前に載るのを10秒待たれます。
    hass.wait_until_succeeds(f"ping -c 1 -W 2 {gateway_address}")

    hass.wait_until_succeeds(find_discovered(ptr_address, ptr_hostname), TIMEOUT)

    # Home Assistantは、ARPとPTRで探し始めた後にDHCPの監視を始めます。
    # 監視より先に流したものは拾われないので、見付かるまで流し直します。
    deadline = time.monotonic() + TIMEOUT.total_seconds()
    while hass.execute(find_discovered(dhcp_address, "dhcp-probe"))[0] != 0:
        assert time.monotonic() < deadline, "DHCPREQUESTから機器が見付かりません"
        with network_of(lan):
            send_dhcp_request(peer_interface, ptr_address, dhcp_address, "dhcp-probe")
        time.sleep(1)
