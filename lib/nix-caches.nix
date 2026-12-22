/**
  Nixのキャッシュサーバ(substituter)のURLと公開鍵。

  型: { lib } -> { public, private, optIn }

  NixOSの`nixos/core/nix-daemon.nix`と、
  home-managerの`home/core/nix-daemon.nix`の両方が使う。
  NixOSの設定はシステムの`nix.conf`にしか届かず、
  MuseのVMやTermuxのように`/etc/nix/nix.conf`を管理しない環境では、
  キャッシュサーバがcache.nixos.orgだけになってしまうので、
  home-managerからもユーザの`nix.conf`に書く。
  同じURLと鍵を両方にリテラルで書くと、片方だけが古いまま残る。
  URLは末尾の`/`まで揃えておくと、
  システムとユーザの両方の`nix.conf`に載っても同じ問い合わせ先として扱われる。

  どれも`{ url, key }`のリスト。

  - `public`: 既定で問い合わせるキャッシュ。認証無しで誰でも読める
  - `private`: 既定で問い合わせるキャッシュのうち、tailnetの中にあるもの。
    読み取りにも認証が要るので、使う側がnetrcも用意する。
    認証情報はキャッシュごとに違い、URLからnetrcの行を導けないので、
    netrcの行は使う側がキャッシュごとに書く。
    今の使う側は`nixos/core/niks3.nix`と`home/core/niks3-private.nix`で、
    どちらもniks3-privateの行だけを書いている。
    ここに足す時はそちらにも行を足す
  - `optIn`: 既定では問い合わせず、
    使うリポジトリのflakeの`nixConfig`で有効にするキャッシュ。
    `trusted-substituters`に載せておくと、信頼されないクライアントからも有効にできる

  `private`のURLはtailnetの名前から組み立てる。
  NixOSの`local.tailscale.tailnet`は`lib/tailnet.nix`を既定値にした読み取り専用のオプションなので、
  ここで`lib/tailnet.nix`を直接読んでも同じ値になる。

  flakeの`nixConfig`はNixが評価せずに読むリテラルなので、ここを参照できない。
  `nixConfig`と、ブートストラップ用の`install.sh`がここと食い違っていないかを、
  このファイルの末尾で確かめる。

  ```nix
  extra-substituters = map (cache: cache.url) localLib.nixCaches.public;
  ```
*/
{ lib }:
let
  nixCaches = {
    public = [
      {
        url = "https://cache.nixos.org/";
        key = "cache.nixos.org-1:6NCHdD59X431o0gWypbMrAURkbJ16ZPMQFGspcDShjY=";
      }
      {
        url = "https://niks3-public.ncaq.net/";
        key = "niks3-public.ncaq.net-1:e/B9GomqDchMBmx3IW/TMQDF8sjUCQzEofKhpehXl04=";
      }
      {
        url = "https://ncaq.cachix.org/";
        key = "ncaq.cachix.org-1:XF346GXI2n77SB5Yzqwhdfo7r0nFcZBaHsiiMOEljiE=";
      }
      {
        url = "https://nix-community.cachix.org/";
        key = "nix-community.cachix.org-1:mB9FSh9qf2dCimDSUo8Zy7bkq5CX+/rkCWyvRCYg3Fs=";
      }
    ];
    private = [
      {
        url = import ./niks3-tailscale-url.nix { inherit lib; } {
          name = "niks3-private";
          tailnet = import ./tailnet.nix;
        };
        key = "niks3-private.ncaq.net-1:YWkzGum1FwpNpWndvuWOrTFCFtDRAYLWFCeH9h78/u0=";
      }
    ];
    optIn = [
      # NixOSのCUDAチームのキャッシュ。
      # unfreeなのでcache.nixos.orgに無いCUDAのパッケージを、
      # `cudaCapabilities`を既定のままにしたものでビルドして載せている。
      # GPUのアーキテクチャを絞ったパッケージはstoreパスが変わるので当たらない。
      # CUDAを使うリポジトリだけが使うものなので、
      # 全てのビルドで問い合わせ先を増やさないように既定には入れない。
      {
        url = "https://cache.nixos-cuda.org/";
        key = "cache.nixos-cuda.org:74DUi4Ye579gUqzH4ziL9IyiJBlDpMRn9MBN8oNan9M=";
      }
    ];
  };

  # このリポジトリはCUDAを使うパッケージをビルドするので、
  # flakeの`nixConfig`では`optIn`のものも有効にしている。
  # `private`はnetrcが無いと読めないので、flakeの`nixConfig`には載せていない。
  all = nixCaches.public ++ nixCaches.optIn;
  flakeNixConfig = (import ../flake.nix).nixConfig;
  installScript = builtins.readFile ../install.sh;
  niks3Public = lib.findFirst (
    cache: cache.url == "https://niks3-public.ncaq.net/"
  ) (throw "niks3-publicが`public`にありません") nixCaches.public;
in
assert lib.assertMsg (
  lib.sort lib.lessThan flakeNixConfig.extra-substituters
  == lib.sort lib.lessThan (map (cache: cache.url) all)
) "flake.nixの`nixConfig.extra-substituters`がlib/nix-caches.nixと食い違っています";
assert lib.assertMsg (
  lib.sort lib.lessThan flakeNixConfig.extra-trusted-public-keys
  == lib.sort lib.lessThan (map (cache: cache.key) all)
) "flake.nixの`nixConfig.extra-trusted-public-keys`がlib/nix-caches.nixと食い違っています";
# `install.sh`はNixを入れる前に動くので、niks3-publicだけをリテラルで書いている。
assert lib.assertMsg (
  lib.hasInfix "extra-substituters = ${niks3Public.url}" installScript
  && lib.hasInfix "extra-trusted-public-keys = ${niks3Public.key}" installScript
) "install.shのniks3-publicのURLか鍵がlib/nix-caches.nixと食い違っています";
nixCaches
