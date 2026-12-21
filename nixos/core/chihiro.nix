# seminarのchihiro共有をこのホストのどこから読めるかを示す。
#
# 共有を読めるようにするのは層やホストごとに別の仕組みで、
# クライアントは`nixos/client/cifs.nix`がCIFSでマウントし、
# seminarは`nixos/host/seminar/chihiro-link.nix`が実体へのリンクを作る。
# 読めるようにしたモジュールがここに場所を書き、
# home-managerの`home/core/chihiro-dir.nix`はそれを見て共有の中へのリンクを置く。
# 読めないホストでは`null`のままにして、壊れたリンクを置かせない。
{ lib, ... }:
{
  options.local.chihiro.mountPoint = lib.mkOption {
    type = lib.types.nullOr lib.types.str;
    default = null;
    description = "chihiro共有を読める場所。読めないホストでは`null`。";
  };
}
