"""機器がLANに繋がった時に流す、DHCPREQUESTのブロードキャストを1つ送ります。

引数は送り出すインタフェースの名前と、そのインタフェースのアドレスと、
求めるアドレスと、名乗るホスト名です。
"""

import fcntl
import socket
import struct
import sys

SIOCGIFHWADDR = 0x8927


def main(interface: str, source: str, address: str, hostname: str) -> None:
    with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as sock:
        device = interface.encode()
        reply = fcntl.ioctl(sock, SIOCGIFHWADDR, struct.pack("256s", device))
        mac = reply[18:24]
        sock.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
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


if __name__ == "__main__":
    main(*sys.argv[1:])
