from test_driver.machine import BaseMachine


def test(
    machine: BaseMachine,
    staging_user: str,
    deploy_public: str,
    deploy_stamp: str,
    curl: str,
    origin: str,
) -> None:
    """ジョブが書いたファイルを、コンテナの中のCaddyが配信することを見ます。

    `staging_user`は、ステージングへ書くジョブのユーザです。
    `deploy_public`はステージングの配信するディレクトリで、`deploy_stamp`は同期を起動する印です。
    `origin`は、Cloudflare Tunnelの転送先のURLです。
    """
    machine.wait_for_unit("cdn-ncaq-net-sync.path")
    machine.succeed(
        f"runuser -u {staging_user} -- sh -c '"
        f"mkdir -p {deploy_public}/sub"
        f" && echo nested > {deploy_public}/sub/b.txt"
        f" && touch {deploy_stamp}"
        "'"
    )
    # 同期が写して、コンテナの中のCaddyが待ち受けを始めるまで待ちます。
    served_body = machine.wait_until_succeeds(
        f"{curl} --fail --silent --show-error --max-time 3 {origin}/sub/b.txt"
    )
    assert served_body == "nested\n", served_body
