# テストVMでも起動するコンテナの中で、
# firewallのルールセットが実際に読み込まれていることを確認します。
# コンテナのfirewallのバックエンドは`nixos/container/template.nix`がnftablesにしていて、
# コンテナの中の`nftables.service`がルールセットを読み込みます。
# 読み込みに失敗してもコンテナは何も絞らないまま動き続けて、ホストからの接続もそのまま通るので、
# コンテナへ繋いで確かめる他のトピックは通ったまま退行します。
{
  lib,
  pkgs,
  config,
  ...
}:
let
  nft = lib.getExe' pkgs.nftables "nft";
  nsenter = lib.getExe' pkgs.util-linux "nsenter";
  # 見るのは、秘密情報が無くてもテストVMで自動で起動するコンテナです。
  # 他のコンテナは秘密情報が無くて起動しないか、socketで起動するものです。
  # テストVMでも実機と同じ`pick`で動くので、
  # `pick`のユーザ名前空間の中で読み込めることもここで見られます。
  startedContainers = lib.filter (name: config.containers ? ${name}) [
    "hass"
    "postgresql"
  ];
  tables = lib.genAttrs startedContainers (
    name:
    let
      table = config.containers.${name}.config.networking.nftables.tables.nixos-fw;
    in
    "${table.family} ${table.name}"
  );
in
if startedContainers == [ ] then null else { inherit nft nsenter tables; }
