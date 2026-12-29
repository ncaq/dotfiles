# 宣言した全てのnftablesのテーブルが、ホストとコンテナで実際に読み込まれていることを確認します。
# 読み込みに失敗しても、何も絞らないまま動き続けて接続も通るので、
# 他の確認は全て通ったまま、境界だけが静かに消えます。
#
# ルールの中身は、構成を評価するだけか、テーブルをコンテナに読み込ませるテストで見ます。
{ lib, config, ... }:
let
  tablesOf =
    guest:
    map (table: "table ${table.family} ${table.name}") (
      lib.filter (table: table.enable) (lib.attrValues guest.networking.nftables.tables)
    );
  # 秘密情報が無くてもテストVMで自動で起動するコンテナです。
  # 他のコンテナは秘密情報が無くて起動しないか、socketで起動するものです。
  # テストVMでも実機と同じ`pick`で動くので、
  # `pick`のユーザ名前空間の中で読み込めることもここで見られます。
  startedContainers = lib.filter (name: config.containers ? ${name}) [
    "hass"
    "postgresql"
    "ynspise"
  ];
in
if !config.networking.nftables.enable then
  null
else
  {
    host_tables = tablesOf config;
    container_tables = lib.genAttrs startedContainers (
      name:
      let
        container = config.containers.${name};
      in
      tablesOf (if container.flake == null then container.config else container.local.guestConfig)
    );
  }
