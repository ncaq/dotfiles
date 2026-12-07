# GitHub Actionsのランナが、終わった後に起動し直されることの前提を確認します。
# ランナのコンテナは秘密情報が無いとテストVMでは起動しないので、
# 評価とブートが通っても、
# ここが壊れたことには気付けません。
#
# ランナはephemeralで、ジョブを1つ終えるたびに終了して登録し直します。
# 上流のモジュールの既定は成功で終わった時だけ起動し直すので、
# 失敗で終わるとコンテナは動いたままランナだけが居なくなります。
# 起動し直す仕組みの振る舞いは`rerun-with-backoff.test.nix`が確かめるので、
# ここでは全てのランナのサービスがその対象になっていることだけを見ます。
# コンテナの構成を評価して読みます。
#
# コンテナのユニットが、登録トークンを発行するサービスを連れて起動することも確認します。
# トークンを置くディレクトリが無いと、コンテナはbind mountに失敗して起動しません。
#
# 設定の適用でコンテナが再起動されないことも確認します。
# 再起動される設定に戻ると、適用のたびに実行中のジョブが殺されます。
#
# `nixos/host/seminar/github-runner`をimportしていないホストにはオプション自体が生えないので、
# `or`で無いものとして扱います。
{ lib, config, ... }:
let
  githubRunnerContainers = config.local.githubRunnerContainers or { };
  rerunUnitsOf = name: config.containers.${name}.config.local.rerunWithBackoff;
  runnersRerun = lib.all (
    name:
    lib.all (
      runner: lib.elem "github-runner-${runner}" (rerunUnitsOf name)
    ) githubRunnerContainers.${name}.runnerNames
  ) (lib.attrNames githubRunnerContainers);
  restartedOnSwitch = lib.filter (name: config.containers.${name}.restartIfChanged) (
    lib.attrNames githubRunnerContainers
  );
in
assert lib.assertMsg runnersRerun "GitHub Actionsのランナのサービスが起動し直す対象になっていません";
assert lib.assertMsg (
  restartedOnSwitch == [ ]
) "設定の適用で再起動されるランナのコンテナがあります: ${lib.concatStringsSep ", " restartedOnSwitch}";
lib.concatStrings (
  lib.mapAttrsToList (
    name: _: # python
    ''
      container_requires = machine.succeed(
          "systemctl show container@${name}.service --property=Requires --value"
      ).split()
      assert "${name}-registration-token.service" in container_requires, container_requires
    '') githubRunnerContainers
)
