import socket
import ssl
from http.client import HTTPSConnection

from nspawn_network import network_of
from test_driver.machine import NspawnMachine

# 静的なAPIトークンの形の`Authorization`です。
# Basic認証はNixがnetrcから送る形で、`nix:abc`をbase64にしたものです。
STATIC_BEARER = "Bearer abc"
STATIC_BASIC = "Basic bml4OmFiYw=="
# JWTの形の`Authorization`です。JWTはヘッダが`{"`で始まるので`eyJ`で始まります。
JWT_BEARER = "Bearer eyJx"

# 送る`Authorization`と、期待するステータスです。
CASES: dict[str, tuple[list[str], int]] = {
    "static bearer": ([STATIC_BEARER], 403),
    "static basic": ([STATIC_BASIC], 403),
    # niks3は先頭の値だけで認証するので、
    # 後ろにJWTの形の値を足して許可リストをすり抜けられないこと。
    "static then jwt": ([STATIC_BEARER, JWT_BEARER], 403),
    # 複数ある要求は、CloudflareのWAFと同じく、順序に依らずに拒否します。
    "jwt then static": ([JWT_BEARER, STATIC_BEARER], 403),
    "jwt bearer": ([JWT_BEARER], 200),
    "anonymous": ([], 200),
}


def status_of(host_name: str, address: str, authorizations: list[str]) -> int:
    """`address`のCaddyへ`host_name`として繋いで、応答のステータスを返します。"""
    # テストのCaddyの証明書は自己署名です。
    context = ssl.create_default_context()
    context.check_hostname = False
    context.verify_mode = ssl.CERT_NONE
    # 既定の下限と同じですが、CodeQLは既定では古い版も許すものとして警告するので明示します。
    context.minimum_version = ssl.TLSVersion.TLSv1_2
    connection = HTTPSConnection(host_name)
    # 名前は引けないので、宛先のアドレスへ自分で繋ぎます。
    connection.sock = context.wrap_socket(
        socket.create_connection((address, 443), timeout=10), server_hostname=host_name
    )
    # `request`では同じ名前のヘッダを複数送れません。
    connection.putrequest("GET", "/nix-cache-info")
    for authorization in authorizations:
        connection.putheader("Authorization", authorization)
    connection.endheaders()
    return connection.getresponse().status


def test(machine: NspawnMachine, addresses: dict[str, list[str]]) -> None:
    """`addresses`は、niks3の名前から、Caddyがその名前を受けるアドレスへの対応です。"""
    machine.wait_for_unit("caddy.service")
    for host_name, listens in addresses.items():
        for address in listens:
            machine.wait_for_open_port(443, address)
            for case, (authorizations, expected) in CASES.items():
                with network_of(machine):
                    status = status_of(host_name, address, authorizations)
                assert status == expected, (host_name, address, case, status)
