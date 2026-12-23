# <./linked/>に存在するファイル全てに対してシンボリックリンクを作成します。
# シンボリックリンクのパスはリポジトリのファイルパスから導かれます。
{ lib, ... }:
let
  baseDir = ./linked;

  files = lib.filesystem.listFilesRecursive baseDir;

  relPath =
    absPath:
    let
      absStr = toString absPath;
      baseStr = "${toString baseDir}/";
    in
    lib.removePrefix baseStr absStr;

  # リポジトリのファイルを直接は指さず、storeへコピーしたものへリンクする標準の方式。
  mkPair = absPath: lib.nameValuePair (relPath absPath) { source = absPath; };

  homeFileAttrs = builtins.listToAttrs (map mkPair files);
in
{
  home.file = homeFileAttrs;
}
