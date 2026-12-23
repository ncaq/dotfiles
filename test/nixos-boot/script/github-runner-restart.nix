# GitHub Actionsのランナが、終わった後に起動し直されることの前提を確認します。
# ランナのコンテナは秘密情報が無いとテストVMでは起動しないので、
# 評価とブートが通っても、
# ここが壊れたことには気付けません。
{ lib, config, ... }:
let
  # `nixos/host/seminar/github-runner`をimportしていないホストにはオプション自体が生えないので、
  # `or`で無いものとして扱います。
  githubRunnerContainers = config.local.githubRunnerContainers or { };
  containerNames = lib.attrNames githubRunnerContainers;
  rerunUnitsOf = name: config.containers.${name}.config.local.rerunWithBackoff;
  # ランナはephemeralで、ジョブを1つ終えるたびに終了して登録し直します。
  # 上流のモジュールの既定は成功で終わった時だけ起動し直すので、
  # 失敗で終わるとコンテナは動いたままランナだけが居なくなります。
  # 起動し直す仕組みの振る舞いは`rerun-with-backoff.test.nix`が確かめるので、
  # ここでは全てのランナのサービスがその対象になっていることだけを見ます。
  runnersRerun = lib.all (
    name:
    lib.all (
      runner: lib.elem "github-runner-${runner}" (rerunUnitsOf name)
    ) githubRunnerContainers.${name}.runnerNames
  ) containerNames;
  # トークンを置くディレクトリが無いと、コンテナはbind mountに失敗して起動しません。
  withoutToken = lib.filter (
    name:
    !lib.elem "${name}-registration-token.service" config.systemd.services."container@${name}".requires
  ) containerNames;
  # 再起動される設定になると、設定の適用のたびに実行中のジョブが殺されます。
  restartedOnSwitch = lib.filter (name: config.containers.${name}.restartIfChanged) containerNames;
in
assert lib.assertMsg runnersRerun "GitHub Actionsのランナのサービスが起動し直す対象になっていません";
assert lib.assertMsg (
  withoutToken == [ ]
) "登録トークンを発行するサービスを連れて起動しないランナのコンテナがあります: ${lib.concatStringsSep ", " withoutToken}";
assert lib.assertMsg (
  restartedOnSwitch == [ ]
) "設定の適用で再起動されるランナのコンテナがあります: ${lib.concatStringsSep ", " restartedOnSwitch}";
null
