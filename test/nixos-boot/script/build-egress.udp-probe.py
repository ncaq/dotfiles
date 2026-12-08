"""UDPを1つ送って、送れたら`sent`を、失敗したらerrnoの名前を出します。

引数は宛先のアドレスとポートです。
"""

import errno
import socket
import sys


def main(host: str, port: int) -> None:
    family = socket.AF_INET6 if ":" in host else socket.AF_INET
    with socket.socket(family, socket.SOCK_DGRAM) as sock:
        sock.setsockopt(socket.SOL_SOCKET, socket.SO_BROADCAST, 1)
        try:
            sock.sendto(b"probe", (host, port))
        except OSError as error:
            print(errno.errorcode.get(error.errno or 0, str(error.errno)))
        else:
            print("sent")


if __name__ == "__main__":
    main(sys.argv[1], int(sys.argv[2]))
