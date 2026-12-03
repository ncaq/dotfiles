/**
  公式のキャッシュに無くビルドが重いものを、
  `.github/workflows/hot-cache.yml`に定期的にビルドさせるための登録先。
  flakeの`hotCacheJobs`が全ホストからこれを集めて、
  属性名とホスト名を組み合わせた名前のジョブにする。

  パッケージを定義しているモジュールが、その場で自分のパッケージを登録する。
  コンテナやhome-managerの中のパッケージをflakeから構成の奥まで辿って取ると、
  モジュールが実際に使うものと黙って食い違うことがあるため。

  1つの属性をGitHubホステッドの4コアのランナ1台が受け持ち、6時間で打ち切られる。
  それに収まる重さのものを1つずつ登録する。

  home-managerのモジュールはNixOSのオプションを設定できないので、
  `home/core/hot-cache-jobs.nix`に同じ名前のオプションを置いて、
  各ユーザが登録したものもここへ集める。
*/
{ lib, config, ... }:
{
  options.local.hotCacheJobs = lib.mkOption {
    type = lib.types.attrsOf lib.types.package;
    default = { };
    description = ''
      定期的にビルドしてキャッシュへ載せるパッケージ。
      ホストが実際に使うものと同じderivationでなければ、キャッシュに載せても当たらない。
    '';
  };

  config.local.hotCacheJobs = lib.mkMerge (
    [
      # CPUに最適化したカーネルは公式のキャッシュに無い。
      # カーネルはCPUだけでなく`boot.kernelPatches`などのホストの構成でも変わるので、
      # ホストが実際に起動するものを取る。
      # WSL2の上で動くホストのようにカーネルを持たないものは登録しない。
      (lib.mkIf config.boot.kernel.enable { kernel = config.system.build.kernel; })
    ]
    ++ lib.mapAttrsToList (_: user: user.local.hotCacheJobs) config.home-manager.users
  );
}
