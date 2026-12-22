/**
  niks3のTailscale Service経由のホスト名を、インスタンスの名前から組み立てる関数。

  型: { lib } -> { name, tailnet } -> String

  Service名は`lib/niks3-tailscale-service.nix`が持っている。
  URLの`lib/niks3-tailscale-url.nix`と、
  netrcで認証情報を結び付ける`nixos/core/niks3.nix`の両方がホスト名を必要とする。
  片方だけ組み立て方が変わると、
  netrcの認証情報が送られずに401で読めなくなるため、
  ホスト名の形はここに集める。

  NixOSモジュールからは`config.local.tailscale.tailnet`を渡す。
  NixOSの`config`を読めないhome-managerからは`localLib.tailnet`を、
  `lib/`の中のファイルからは`lib/tailnet.nix`を渡す。

  ```nix
  host = localLib.niks3TailscaleHost {
    name = "niks3-private";
    tailnet = config.local.tailscale.tailnet;
  };
  ```
*/
{ lib }:
{
  name,
  tailnet,
}:
let
  service = import ./niks3-tailscale-service.nix name;
in
"${lib.removePrefix "svc:" service}.${tailnet}"
