/**
  niks3-privateのTailscale Service経由のホスト名を組み立てる関数。

  型: { lib, tailnet } -> String

  Service名は`lib/niks3-private-tailscale-service.nix`が持っている。
  URLの`lib/niks3-private-tailscale-url.nix`と、
  netrcで認証情報を結び付ける`nixos/core/niks3.nix`の両方がホスト名を必要とする。
  片方だけ組み立て方が変わると、
  netrcの認証情報が送られずに401で読めなくなるため、
  ホスト名の形はここに集める。

  NixOSモジュールからは`config.local.tailscale.tailnet`を渡す。
  NixOSの`config`を読めないhome-managerからは`localLib.tailnet`を、
  `lib/`の中のファイルからは`lib/tailnet.nix`を渡す。

  使う側は`localLib.niks3PrivateTailscaleHost`にtailnetを渡して呼ぶ。

  ```nix
  host = localLib.niks3PrivateTailscaleHost config.local.tailscale.tailnet;
  ```
*/
{ lib, tailnet }:
let
  service = import ./niks3-private-tailscale-service.nix;
in
"${lib.removePrefix "svc:" service}.${tailnet}"
