from test_driver.machine import BaseMachine


def test(machine: BaseMachine, clients: list[str], healthcheck_psql: str) -> None:
    """`clients`は、中継のソケットを持つクライアントのユーザです。
    `healthcheck_psql`は、`healthcheck`のユーザとして自分のソケットへ繋ぐpsqlのコマンドです。
    """
    machine.wait_for_unit("postgresql-ready.service")
    # コンテナのクライアントは秘密情報が無くてテストVMでは起動しないので、
    # ソケットの所有者がホストから同じユーザに見えることだけを見ます。
    # クライアントのコンテナへも同じIDのままidmapで渡すので、
    # ホストで揃っていればコンテナの中でも揃います。
    for client in clients:
        socket = f"/run/postgresql-client/{client}/.s.PGSQL.5432"
        owner = machine.succeed(f"stat -c '%U:%G:%a' {socket}").strip()
        assert owner == f"{client}:{client}:660", (socket, owner)
    # 実際に繋ぐのは、ホストで動く`healthcheck`だけです。
    # `postgresql-ready.service`は接続の受け付けまでしか保証せず、
    # ロールとデータベースを作る`postgresql-setup`が終わっているとは限らないので、
    # 繋がるまでリトライで待ちます。
    user = machine.wait_until_succeeds(
        f"{healthcheck_psql} -d healthcheck -tAc 'SELECT current_user'"
    ).strip()
    assert user == "healthcheck", user
    # 自分のソケットから他のユーザを名乗っても、中継のユーザと一致しないので断られます。
    # 上で繋がった後なので、setupは済んでいます。
    # 繋がらないこと自体はソケットの不備でも起きるので、断られた理由まで見ます。
    output = machine.fail(
        f"{healthcheck_psql} -U postgres -d postgres -tAc 'SELECT 1' 2>&1"
    )
    assert 'Peer authentication failed for user "postgres"' in output, output
