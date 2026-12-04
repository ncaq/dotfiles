# テストVMから`/etc/nixos-flake`を外します。
#
# 実機では`nixos/core/nix-daemon.nix`がflakeのソース全体へのリンクとして置いていて、
# リポジトリのどのファイルを変えてもリンク先が変わります。
# テストVMに残すと、ドキュメントや他のホストだけの設定のような、
# そのホストの構成に関係ない変更でもテストVMの構成が変わり、
# 全ホストのブートテストがキャッシュから取れずにやり直しになります。
# NixOS Testが`system.nixos.label`などを固定値にして、
# 無用な再テストを避けているのと同じ理由です。
#
# 読むのはGCの前に全ホストのクロージャを評価する`nix-gc-root-hosts`だけで、
# ブートテストでは動かしません。
{ lib, ... }:
{
  environment.etc."nixos-flake".enable = lib.mkForce false;
}
