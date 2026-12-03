# PostgreSQLのクライアントが、自分専用の中継のソケットから自分のユーザとして繋がることを確認します。
# 仕組みは`nixos/host/seminar/postgresql.nix`に書いています。
#
# PostgreSQLのコンテナとクライアントは別々のユーザ名前空間にいるので、
# 中継のソケットの所有者がidmapで揃わなかったり、
# 中継がクライアントのユーザで動かなかったりすると、
# 評価は通ったまま全てのクライアントが繋がらなくなります。
# 逆に中継のユーザを取り違えると、他のユーザとして繋がってしまいます。
#
# コンテナのクライアントは秘密情報が無くてテストVMでは起動しないので、
# 繋ぐのはホストで動く`healthcheck`だけです。
# コンテナのクライアントについては、ソケットの所有者がホストから同じユーザに見えることを見ます。
# クライアントのコンテナへも同じIDのままidmapで渡すので、
# ホストで揃っていればコンテナの中でも揃います。
#
# ホストにはpsqlが無いので、
# コンテナへ入れてあるPostgreSQLパッケージのpsqlをホスト側から直接使います。
{ lib, config, ... }:
let
  clients = config.postgresClient or [ ];
  psql = lib.getExe' config.containers.postgresql.config.services.postgresql.finalPackage "psql";
  healthcheckPsql = "runuser -u healthcheck -- ${psql} -h /run/postgresql-client/healthcheck";
in
lib.optionalString (lib.elem "healthcheck" clients) # python
  ''
    machine.wait_for_unit("postgresql-ready.service")
    for client in ${builtins.toJSON clients}:
        socket = f"/run/postgresql-client/{client}/.s.PGSQL.5432"
        owner = machine.succeed(f"stat -c '%U:%G:%a' {socket}").strip()
        assert owner == f"{client}:{client}:660", (socket, owner)
    # `postgresql-ready.service`は接続の受け付けまでしか保証せず、
    # ロールとデータベースを作る`postgresql-setup`が終わっているとは限らないので、
    # 繋がるまでリトライで待ちます。
    user = machine.wait_until_succeeds(
        "${healthcheckPsql} -d healthcheck -tAc 'SELECT current_user'"
    ).strip()
    assert user == "healthcheck", user
    # 自分のソケットから他のユーザを名乗っても、中継のユーザと一致しないので断られます。
    # 上で繋がった後なので、setupは済んでいます。
    # 繋がらないこと自体はソケットの不備でも起きるので、断られた理由まで見ます。
    output = machine.fail(
        "${healthcheckPsql} -U postgres -d postgres -tAc 'SELECT 1' 2>&1"
    )
    assert 'Peer authentication failed for user "postgres"' in output, output
  ''
