# GitHub Actionsのセルフホステッドランナのジョブ開始フック。
# 何をするかは`src/job-started-hook.ts`の冒頭に書いています。
#
# ランナの`ACTIONS_RUNNER_HOOK_JOB_STARTED`へは、
# `.js`ではなく`.sh`のラッパを渡します。
# `.js`を直接指定すると、
# github-runner 2.334.0では`.js`フックのセットアップが、
# .NET由来のパスエラー("Second path fragment must not be a drive or UNC name")で失敗します。
# GitHubが公式にサポートするフック形式は`.sh`と`.ps1`のみなので、
# nixpkgsのnodeでjsを実行する`.sh`ラッパ経由で呼び出します。
# これによりランナ内蔵nodeのパス解決にも依存しなくなります。
{
  lib,
  buildNpmPackage,
  importNpmLock,
  makeWrapper,
  nodejs,
}:
buildNpmPackage {
  pname = "github-runner-job-started-hook";
  version = "0.0.0";
  # TypeScriptとビルドの設定だけを入れて、
  # 関係の無いファイルの変更でビルドし直さないようにします。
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
  nativeBuildInputs = [ makeWrapper ];
  dontNpmInstall = true;
  # 吐き出されるコードはピュアなJavaScriptなのでアーキテクチャ非依存です。
  installPhase = ''
    runHook preInstall
    mkdir -p "$out/lib"
    cp -r dist/. "$out/lib"
    makeWrapper ${lib.getExe nodejs} "$out/bin/job-started-hook.sh" \
      --add-flags "$out/lib/job-started-hook.js"
    runHook postInstall
  '';
  meta = {
    description = "GitHub Actionsのセルフホステッドランナで信頼できないPRのジョブを拒否するジョブ開始フック";
    mainProgram = "job-started-hook.sh";
    license = lib.licenses.mit;
  };
}
