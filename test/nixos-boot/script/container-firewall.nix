# テストVMでも起動するコンテナの中で、
# firewallのルールセットが実際に読み込まれていることを確認します。
# コンテナのfirewallのバックエンドは`nixos/native-linux/container-template.nix`がnftablesにしていて、
# コンテナの中の`nftables.service`がルールセットを読み込みます。
# 読み込みに失敗してもコンテナは何も絞らないまま動き続けて、ホストからの接続もそのまま通るので、
# コンテナへ繋いで確かめる他のトピックは通ったまま退行します。
#
# 見るのは、秘密情報が無くてもテストVMで起動するcdnとpostgresqlです。
# 他のコンテナは秘密情報が無くて起動に失敗するか、socketで起動するものです。
# テストVMでもどちらも実機と同じ`pick`で動くので、
# `pick`のユーザ名前空間の中で読み込めることもここで見られます。
#
# テーブルは設定から直接参照するので、
# コンテナのバックエンドがiptablesへ戻れば、この検査ごと消えるのではなく、
# 属性が無いという評価エラーで止まります。
#
# コンテナの中のコマンドには頼らずに、
# ホストの`nft`でコンテナのネットワーク名前空間へ入って見ます。
{
  lib,
  pkgs,
  config,
  ...
}:
let
  nft = lib.getExe' pkgs.nftables "nft";
  nsenter = lib.getExe' pkgs.util-linux "nsenter";
  startedContainers = lib.filter (name: config.containers ? ${name}) [
    "cdn"
    "postgresql"
  ];
  # コンテナの名前から、`nft list table`へ渡すテーブルの指定への対応。
  tables = lib.genAttrs startedContainers (
    name:
    let
      table = config.containers.${name}.config.networking.nftables.tables.nixos-fw;
    in
    "${table.family} ${table.name}"
  );
in
if startedContainers == [ ] then null else { inherit nft nsenter tables; }
