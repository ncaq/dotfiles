# コンテナとmicroVMの中のjournalが構造を保ったまま実際にホストの受け手まで届いていて、
# `machine-log`(`nixos/isolate/machine-log.nix`)で読めることを確認します。
# 届く経路は、コンテナではbind mountしたソケット、microVMではvsockで、
# どちらもマシンを実際に起動しないと繋がっているか分かりません。
#
# `wheel`のユーザが読めることもここで見ます。
# 読めるようにしているのはACLで、
# Nixのビルドのサンドボックスの中で動くコンテナのテストではACLを付けられません。
#
# 全てのマシンに送る設定が入っていることは、
# `nixos/container/log.nix`と`nixos/microvm/log.nix`のassertionが見ています。
{
  lib,
  config,
  startsInTestVm,
  ...
}:
let
  # 見られるのは、テストVMでも起動するマシンだけです。
  # microVMは`startsInTestVm`のもの、
  # コンテナは秘密情報が無くてもテストVMで起動するpostgresqlです。
  vmNames = lib.filter startsInTestVm (lib.attrNames (config.microvm.vms or { }));
  startedUnits =
    lib.genAttrs vmNames (name: "microvm@${name}.service")
    // lib.optionalAttrs (config.containers ? postgresql) {
      postgresql = "container@postgresql.service";
    };
  wheelUsers = lib.filter (
    name:
    let
      user = config.users.users.${name};
    in
    user.isNormalUser && lib.elem "wheel" user.extraGroups
  ) (lib.attrNames config.users.users);
in
if startedUnits == { } then
  null
else
  assert lib.assertMsg (wheelUsers != [ ]) "ログを読めることを確かめる`wheel`のユーザが居ません";
  {
    started_units = startedUnits;
    wheel_user = lib.head wheelUsers;
  }
