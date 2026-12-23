# `postgresExtension`で宣言した拡張が実際に作られることを確認します。
# `CREATE EXTENSION`は`postgresql-setup`がsuperuserで実行しますが、
# CIの評価チェックはtoplevelの評価だけなので、
# `lib.mkAfter`で継ぎ足したスクリプトの構文やpsqlの呼び出しの誤りを検出できず、
# 実機へ適用して初めて失敗します。
{ lib, config, ... }:
let
  postgresExtensions = config.postgresExtension or { };
  # ホストにはpsqlが無いので、
  # コンテナへ入れてあるPostgreSQLパッケージのpsqlを使います。
  psql = lib.getExe' config.containers.postgresql.config.services.postgresql.finalPackage "psql";
in
if postgresExtensions == { } then
  null
else
  {
    inherit psql;
    extensions = postgresExtensions;
  }
