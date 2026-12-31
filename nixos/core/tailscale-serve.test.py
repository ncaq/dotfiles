import errno
import socket
from http.client import HTTPConnection

from nspawn_network import network_of
from test_driver.machine import NspawnMachine


def response_of(port: int, host: str, method: str) -> tuple[int, str | None]:
    """リダイレクタへ1つ投げて、ステータスとリダイレクト先を返します。"""
    connection = HTTPConnection("::1", port, timeout=10)
    try:
        connection.request(method, "/foo?a=1", headers={"Host": host})
        response = connection.getresponse()
        return response.status, response.getheader("Location")
    finally:
        connection.close()


def test(machine: NspawnMachine, redirect_port: int, tailnet: str) -> None:
    machine.wait_for_unit("caddy.service")
    machine.wait_for_open_port(redirect_port, "::1")

    def assert_response(
        host: str, expected: tuple[int, str | None], method: str = "GET"
    ) -> None:
        with network_of(machine):
            actual = response_of(redirect_port, host, method)
        assert actual == expected, f"Host: {host} ({method}) -> {actual}"

    redirected = (308, f"https://example.{tailnet}/foo?a=1")
    rejected = (400, None)

    assert_response(f"example.{tailnet}", redirected)

    # `{host}`はHostヘッダからポートを除いた値なので、
    # ポート付きで来てもリダイレクト先にポートは付きません。
    # 別のプレースホルダへ書き換えると`:80`が混入して壊れます。
    assert_response(f"example.{tailnet}:80", redirected)

    # 301ではなく308を選んでいるのはメソッドを保存するためなので、
    # 非冪等なメソッドでもリダイレクトされることまで見ます。
    assert_response(f"example.{tailnet}", redirected, method="POST")

    assert_response("evil.example.com", rejected)

    # IPv4のloopbackでは待ち受けていないことを見ます。
    with network_of(machine), socket.socket(socket.AF_INET) as sock:
        assert sock.connect_ex(("127.0.0.1", redirect_port)) == errno.ECONNREFUSED
