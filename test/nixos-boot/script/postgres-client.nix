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
if !lib.elem "healthcheck" clients then
  null
else
  {
    inherit clients;
    healthcheck_psql = healthcheckPsql;
  }
