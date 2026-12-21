# seminarのchihiro共有の中のディレクトリを、ホームディレクトリから辿れるようにする。
# 共有を読める場所はNixOSの`local.chihiro.mountPoint`が示す。
# NixOSの外や共有を読めないホストでは、壊れたリンクを置かないように何もしない。
{
  lib,
  config,
  osConfig ? null,
  ...
}:
let
  mountPoint = osConfig.local.chihiro.mountPoint or null;
in
lib.mkIf (mountPoint != null) {
  home.file = {
    "Videos" = {
      source = config.lib.file.mkOutOfStoreSymlink "${mountPoint}/Videos";
    };
  };
}
