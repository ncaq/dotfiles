import socket
from collections.abc import Callable
from contextlib import AbstractContextManager
from urllib.request import urlopen

from nspawn_filesystem import path_in
from nspawn_network import network_of
from test_driver.machine import NspawnMachine


def is_refused(address: str, port: int) -> bool:
    """待ち受けが無くて、接続をすぐに拒否されるかを返します。"""
    try:
        socket.create_connection((address, port), timeout=3).close()
    except ConnectionRefusedError:
        return True
    return False


def test(
    machine: NspawnMachine,
    subtest: Callable[[str], AbstractContextManager[None]],
) -> None:
    machine.wait_for_unit("caddy.service")

    # admin APIをUNIXソケットへ移せているかを確認します。
    # 設定が外れてもCaddyは既定の`localhost:2019`で普通に起動してしまうので、
    # 他のテストは全て通ったまま無言で退行します。
    # `localhost`がどちらのアドレスになっても気付けるように、両方のloopbackを試します。
    with subtest("admin APIはUNIXソケットだけで待ち受ける"):
        assert path_in(machine, "/run/caddy/admin.sock").is_socket()
        with network_of(machine):
            for address in ["::1", "127.0.0.1"]:
                assert is_refused(address, 2019), address

    # 死活監視用のエンドポイントを確認します。
    # 監視エージェントがここを叩いているので、
    # パスやポートが変わると監視だけが静かに落ちます。
    # `::1`に限定できているかも合わせて見ます。
    with subtest("死活監視用のエンドポイント"):
        machine.wait_for_open_port(2020, "::1")
        with network_of(machine):
            with urlopen("http://[::1]:2020/health", timeout=3) as response:
                assert response.status == 200, response.status
            assert is_refused("127.0.0.1", 2020)
