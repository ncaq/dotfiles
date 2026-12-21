# コンテナのプロファイルとGCのルートのディレクトリが、
# `nosuid`の付いたマウントになっていることを確認します。
# `nixos/container/profile-mount.nix`が重ねているマウントです。
#
# 条件やオプションが書き換えられて`nosuid`が抜けても、評価もブートも通ったまま、
# コンテナの中のrootが置いたsetuidのファイルが、ホストで効くようになります。
#
# テストVMはホストの`fileSystems`を持たないので、実際のマウントは見られません。
# 受け取る`config`は実機の構成なので、そこに入っていることを`assert`で確かめます。
# 動かして確かめるものが無いので、`.py`は持たずに`null`を返します。
#
# 発火条件は守りたいもの(コンテナを持つホスト)にして、
# 守り方(マウントの宣言の有無)には連動させません。
# 宣言が消えれば、この検査ごと消えるのではなく、ここで止まります。
{
  lib,
  config,
  ...
}:
let
  directories = [
    "/nix/var/nix/profiles/per-container"
    "/nix/var/nix/gcroots/per-container"
  ];
  withoutNosuid = lib.filter (
    directory: !lib.elem "nosuid" (config.fileSystems.${directory}.options or [ ])
  ) directories;
in
assert lib.assertMsg (
  config.containers == { } || withoutNosuid == [ ]
) "コンテナへ読み書きできる形で渡すディレクトリが、`nosuid`の付いたマウントになっていません: ${lib.concatStringsSep ", " withoutNosuid}";
null
