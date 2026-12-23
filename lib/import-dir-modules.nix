/**
  importDirModules: ディレクトリの中のモジュールを、`imports`へ渡すパスのリストにする関数。

  型: Path -> [Path]
*/
{ lib }:
dir:
let
  dirEntries = builtins.readDir dir;
  moduleEntries = lib.filterAttrs (
    name: type:
    (
      type == "regular"
      && lib.hasSuffix ".nix" name
      # 呼び出し元の`default.nix`自身を読み込まないため。
      && name != "default.nix"
      # モジュールの隣に置いたテストは、`test/collect-nix-tests.nix`が集める。
      && !(lib.hasSuffix ".test.nix" name)
    )
    # サブディレクトリの中身は、そのサブディレクトリの`default.nix`が読み込む。
    || (type == "directory" && builtins.pathExists (lib.path.append dir "${name}/default.nix"))
  ) dirEntries;
in
lib.mapAttrsToList (name: _: lib.path.append dir name) moduleEntries
