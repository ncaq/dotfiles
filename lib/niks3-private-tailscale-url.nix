/**
  niks3-privateのTailscale Service経由のURLを組み立てる関数。

  型: { lib, tailnet } -> String

  ホスト名は`lib/niks3-private-tailscale-host.nix`が持っている。
  そこからHTTPSのURLを作る手順まで各所で書くと、
  schemeと末尾の`/`の付け方が呼び出し側の数だけ散らばるため、
  URLの形はここに集める。

  末尾の`/`は`lib/nix-caches.nix`の他のsubstituter URLに揃えている。

  NixOSモジュールからは`config.local.tailscale.tailnet`を渡す。
  home-managerから呼ばれるパッケージはNixOSの`config`を読めないため、
  `localLib.tailnet`を渡す。
  `lib/nix-caches.nix`のような`lib/`の中のファイルは、
  `lib/tailnet.nix`を直接`import`して渡す。

  使う側は`localLib.niks3PrivateTailscaleUrl`にtailnetを渡して呼ぶ。

  ```nix
  url = localLib.niks3PrivateTailscaleUrl config.local.tailscale.tailnet;
  ```
*/
{ lib, tailnet }:
let
  host = import ./niks3-private-tailscale-host.nix { inherit lib tailnet; };
in
"https://${host}/"
