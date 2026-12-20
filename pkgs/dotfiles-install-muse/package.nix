# `install.sh`がMuseのVMで動かす、Nixの用意から構成の適用までの処理。
#
# MuseのVMにはNixがまだ無いので、
# `install.sh`はこのパッケージをNixでビルドせずに、
# VMに入っているNode.jsへ`src/muse.ts`を直接渡して実行します。
# 処理の詳しい流れは`src/muse.ts`の冒頭に書いています。
#
# Node.jsは型を取り除いて実行するだけで型を検査しないので、
# このderivationは型の誤りや型の除去だけでは動かない書き方を、
# Museで実行する前に`tsc`で検出するためのものです。
# 他の自作パッケージと同じくflakeの`checks`でビルドされます。
# 出力は型検査を通したソースだけで、実行ファイルは作りません。
# ブートストラップはbubblewrapの中で`/nix`を別のものに差し替えるので、
# ストアに置いたソースやNode.jsからは動かせないためです。
{
  lib,
  buildNpmPackage,
  importNpmLock,
}:
buildNpmPackage {
  pname = "dotfiles-install-muse";
  version = "0.0.0";
  # TypeScriptと型検査の設定だけを入れて、
  # 関係の無いファイルの変更で検査し直さないようにします。
  src = lib.fileset.toSource {
    root = ./.;
    fileset = lib.fileset.unions [
      ./package.json
      ./package-lock.json
      ./tsconfig.json
      ./src
    ];
  };
  npmDeps = importNpmLock { npmRoot = ./.; };
  inherit (importNpmLock) npmConfigHook;
  npmBuildScript = "typecheck";
  dontNpmInstall = true;
  installPhase = ''
    runHook preInstall
    cp -r src "$out"
    runHook postInstall
  '';
  # 隣の`dotfiles-install`のように`nix run`できると誤解されないように、
  # `nix flake show`などから見える説明にも実行できないことを書きます。
  meta = {
    description = "MuseのVMでinstall.shがNode.jsに直接渡すTypeScriptを型検査したもの。実行ファイルは無い";
    license = lib.licenses.asl20;
  };
}
