/**
  niks3のTailscale Service経由のURLを、インスタンスの名前から組み立てる関数。

  型: { lib } -> { name, tailnet } -> String

  ホスト名は`lib/niks3-tailscale-host.nix`が持っている。
  そこからHTTPSのURLを作る手順まで各所で書くと、
  schemeと末尾の`/`の付け方が呼び出し側の数だけ散らばるため、
  URLの形はここに集める。

  末尾の`/`は`lib/nix-caches.nix`の他のsubstituter URLに揃えている。

  `tailnet`の渡し方は`lib/niks3-tailscale-host.nix`と同じ。

  ```nix
  url = localLib.niks3TailscaleUrl {
    name = "niks3-private";
    tailnet = config.local.tailscale.tailnet;
  };
  ```
*/
{ lib }:
args:
let
  host = import ./niks3-tailscale-host.nix { inherit lib; } args;
in
"https://${host}/"
