# コンテナのプロファイルとGCのルートのディレクトリが、
# `nosuid`の付いたマウントになっていることを確認します。
# `nixos/container/profile-mount.nix`が重ねているマウントです。
#
# 条件やオプションが書き換えられて`nosuid`が抜けても、評価もブートも通ったまま、
# コンテナの中のrootが置いたsetuidのファイルが、ホストで効くようになります。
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
