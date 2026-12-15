# `install.sh`がMuseのVMで`node`に直接渡すTypeScriptを、`tsc`で型検査するチェック。
#
# Node.jsは型を取り除いて実行するだけで型を検査しないので、
# 型の誤りや型の除去だけでは動かない書き方を、Museで実行する前にここで検出します。
# `flake.nix`の`checks`に入れています。
{
  lib,
  buildNpmPackage,
  importNpmLock,
}:
buildNpmPackage {
  pname = "dotfiles-install-typecheck";
  version = "0.0.0";
  # TypeScriptと型検査の設定だけを入れて、
  # 関係の無いファイルの変更で検査し直さないようにします。
  src = lib.fileset.toSource {
    root = ./.;
    fileset = lib.fileset.unions [
      ./package.json
      ./package-lock.json
      ./tsconfig.json
      (lib.fileset.fileFilter (file: file.hasExt "ts") ./.)
    ];
  };
  npmDeps = importNpmLock { npmRoot = ./.; };
  inherit (importNpmLock) npmConfigHook;
  npmBuildScript = "typecheck";
  dontNpmInstall = true;
  installPhase = ''
    runHook preInstall
    touch "$out"
    runHook postInstall
  '';
}
