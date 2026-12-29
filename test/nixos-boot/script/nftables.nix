# 宣言した全てのnftablesのテーブルが、ホストとコンテナで実際に読み込まれていることを確認します。
# 読み込みに失敗しても、何も絞らないまま動き続けて接続も通るので、
# 他の確認は全て通ったまま、境界だけが静かに消えます。
#
# テストVMでも実機と同じ`pick`で動くので、
# `pick`のユーザ名前空間の中で読み込めることもここで見られます。
#
# ルールの中身は、構成を評価するだけか、テーブルをコンテナに読み込ませるテストで見ます。
{
  lib,
  config,
  startedContainers,
  ...
}:
let
  tablesOf =
    guest:
    map (table: "table ${table.family} ${table.name}") (
      lib.filter (table: table.enable) (lib.attrValues guest.networking.nftables.tables)
    );
in
assert lib.assertMsg config.networking.nftables.enable "nftablesが無効なので、宣言したテーブルが読み込まれません";
{
  host_tables = tablesOf config;
  container_tables = lib.mapAttrs (
    name: _: tablesOf config.containers.${name}.local.guestConfig
  ) startedContainers;
}
