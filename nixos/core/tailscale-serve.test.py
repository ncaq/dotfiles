from test_driver.machine import BaseMachine


def test(machine: BaseMachine, redirect_port: int, tailnet: str) -> None:
    machine.wait_for_unit("caddy.service")
    machine.wait_for_open_port(redirect_port, "::1")

    def assert_response(
        host: str, expected: str, method: str = "GET", path: str = "/foo?a=1"
    ) -> None:
        """リダイレクタへ1つ投げて`<ステータス> <リダイレクト先>`が期待通りか見ます。

        `grep`へ繋ぐとパイプの終了コードが`grep`のものになり、
        curl自身の失敗が握り潰されて原因が読めなくなるので、
        判定はPython側で行います。
        400を期待するケースがあるので`--fail`は付けません。
        """
        actual = machine.succeed(
            "curl --silent --show-error --output /dev/null"
            f" --request {method} --header 'Host: {host}'"
            " --write-out '%{http_code} %{redirect_url}'"
            f" 'http://[::1]:{redirect_port}{path}'"
        )
        assert actual == expected, f"Host: {host} ({method}) -> {actual}"

    redirected = f"308 https://example.{tailnet}/foo?a=1"
    # 弾かれた時はリダイレクト先が空なので末尾に区切りの空白だけが残ります。
    rejected = "400 "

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
    machine.fail(f"curl --silent --max-time 3 http://127.0.0.1:{redirect_port}/")
