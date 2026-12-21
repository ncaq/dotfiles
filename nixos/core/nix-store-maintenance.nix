{
  lib,
  hostName,
  hostInfo,
  ...
}:
{
  # ストアのGCと最適化の起動の流れは、パッケージの隣にある。
  # 負荷の検査と打ち切りのコマンドと対になっていて、パッケージのテストもそのユニットを動かすため。
  #
  # NixOS Containerのゲストとして動くホストでは読み込まない。
  # ストアはコンテナを動かすホストのもので、GCも最適化もそのホストが行う。
  # 構成の`boot.isNspawnContainer`は`imports`を決めるのには使えないので、静的な`hostInfo`で見る。
  imports = lib.optional (
    !(hostInfo.${hostName}.container or false)
  ) ../../pkgs/nix-store-maintenance/module.nix;
}
