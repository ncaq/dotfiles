import shlex

from test_driver.machine import BaseMachine

# 静的なAPIトークンの形の`Authorization`。
# Basic認証はNixがnetrcから送る形で、`nix:abc`をbase64にしたもの。
STATIC_BEARER = "Authorization: Bearer abc"
STATIC_BASIC = "Authorization: Basic bml4OmFiYw=="
# JWTの形の`Authorization`。JWTはヘッダが`{"`で始まるので`eyJ`で始まる。
JWT_BEARER = "Authorization: Bearer eyJx"


def test(machine: BaseMachine, curl: str, ip: str, endpoints: dict[str, str]) -> None:
    """`endpoints`は、niks3の名前から、Caddyがその名前を受けているアドレスの1つへの対応です。"""
    machine.wait_for_unit("caddy.service")
    # テストVMではランナのコンテナも起動しないので、
    # Caddyが待ち受けるvethのホスト側アドレスはインタフェースごと存在しない。
    # そのアドレスをloopbackに付けて、ホスト自身から繋ぐ。
    for address in sorted(set(endpoints.values())):
        machine.succeed(f"{ip} -6 address add {address}/128 dev lo nodad")

    def status(host: str, address: str, headers: list[str]) -> str:
        args = [
            curl,
            "--silent",
            "--insecure",
            "--output",
            "/dev/null",
            "--write-out",
            "%{http_code}",
            "--resolve",
            f"{host}:443:[{address}]",
        ]
        for header in headers:
            args += ["--header", header]
        args.append(f"https://{host}/nix-cache-info")
        return machine.succeed(shlex.join(args)).strip()

    for host, address in endpoints.items():
        machine.wait_until_succeeds(
            f"{curl} --silent --insecure --output /dev/null"
            f" --resolve {host}:443:[{address}] https://{host}/health"
        )
        rejected = {
            "static bearer": [STATIC_BEARER],
            "static basic": [STATIC_BASIC],
            # niks3は先頭の値だけで認証するので、
            # 後ろにJWTの形の値を足して許可リストをすり抜けられないこと。
            "two authorizations": [STATIC_BEARER, JWT_BEARER],
        }
        for case, headers in rejected.items():
            code = status(host, address, headers)
            assert code == "403", (host, case, code)
        allowed = {
            "jwt bearer": [JWT_BEARER],
            "anonymous": [],
        }
        for case, headers in allowed.items():
            code = status(host, address, headers)
            assert code != "403", (host, case, code)
