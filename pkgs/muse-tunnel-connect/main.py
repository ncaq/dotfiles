# HTTP CONNECT helper for reaching tailnet machines through the runtime
# Tailscale proxy (the HTTPS_PROXY endpoint with its port changed to 3130).
# Usage: tunnel-connect.py <dest-host> <dest-port>
# Intended as an ssh ProxyCommand. Proxy credentials come from the
# HTTPS_PROXY environment variable and are never printed.
import base64
import os
import socket
import sys
import threading
import urllib.parse


def main() -> None:
    host, port = sys.argv[1], int(sys.argv[2])
    proxy = os.environ["HTTPS_PROXY"]
    u = urllib.parse.urlparse(proxy)
    s = socket.create_connection((u.hostname, 3130), timeout=30)
    req = f"CONNECT {host}:{port} HTTP/1.1\r\nHost: {host}:{port}\r\n"
    if u.username:
        user = urllib.parse.unquote(u.username)
        password = urllib.parse.unquote(u.password or "")
        cred = f"{user}:{password}"
        token = base64.b64encode(cred.encode()).decode()
        req += f"Proxy-Authorization: Basic {token}\r\n"
    req += "\r\n"
    s.sendall(req.encode())
    buf = b""
    while b"\r\n\r\n" not in buf:
        chunk = s.recv(4096)
        if not chunk:
            sys.exit("proxy closed the connection")
        buf += chunk
    status = buf.split(b"\r\n", 1)[0]
    if b" 200 " not in status:
        sys.stderr.write(f"CONNECT failed: {status!r}\n")
        sys.exit(1)
    leftover = buf.split(b"\r\n\r\n", 1)[1]

    def sock_to_stdout() -> None:
        try:
            if leftover:
                os.write(1, leftover)
            while True:
                data = s.recv(65536)
                if not data:
                    break
                os.write(1, data)
        except OSError:
            pass
        os._exit(0)

    t = threading.Thread(target=sock_to_stdout, daemon=True)
    t.start()
    try:
        while True:
            data = os.read(0, 65536)
            if not data:
                break
            s.sendall(data)
    except OSError:
        pass
    try:
        s.shutdown(socket.SHUT_WR)
    except OSError:
        pass
    t.join(timeout=5)


if __name__ == "__main__":
    main()
