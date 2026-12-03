/**
  home-managerのパッケージのうち、
  公式のキャッシュに無くビルドが重いものの登録先。

  NixOSのホストでは`nixos/core/hot-cache-jobs.nix`がこれを集めて、
  ホストのものと合わせて定期的にビルドさせる。
  NixOSの外のhome-managerでは何にも使われない。
*/
{ lib, ... }:
{
  options.local.hotCacheJobs = lib.mkOption {
    type = lib.types.attrsOf lib.types.package;
    default = { };
    description = ''
      定期的にビルドしてキャッシュへ載せるパッケージ。
      詳しくはNixOSの同じ名前のオプションに書いている。
    '';
  };
}
