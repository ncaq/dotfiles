# GitHub Actionsのランナが、終わった後に起動し直されることの前提を、実機の構成で確かめる。
# ランナのコンテナは秘密情報が無いと起動しないので、
# ここが壊れても、評価とブートが通ったまま実機で初めて気付くことになる。
{ lib, seminar }:
let
  inherit (seminar) config;
  inherit (config.local) githubRunnerContainers;
  containerNames = lib.attrNames githubRunnerContainers;
  # ランナはephemeralで、ジョブを1つ終えるたびに終了して登録し直す。
  # 上流のモジュールの既定は成功で終わった時だけ起動し直すので、
  # 失敗で終わるとコンテナは動いたままランナだけが居なくなる。
  # 起動し直す仕組みの振る舞いは`rerun-with-backoff.test.nix`が確かめるので、
  # ここでは全てのランナのサービスがその対象になっていることだけを見る。
  withoutRerun = lib.concatMap (
    name:
    lib.subtractLists config.containers.${name}.config.local.rerunWithBackoff (
      map (runner: "github-runner-${runner}") githubRunnerContainers.${name}.runnerNames
    )
  ) containerNames;
  # トークンを置くディレクトリが無いと、コンテナはbind mountに失敗して起動しない。
  withoutToken = lib.filter (
    name:
    !lib.elem "${name}-registration-token.service" config.systemd.services."container@${name}".requires
  ) containerNames;
  # 再起動される設定になると、設定の適用のたびに実行中のジョブが殺される。
  restartedOnSwitch = lib.filter (name: config.containers.${name}.restartIfChanged) containerNames;
in
assert lib.assertMsg (
  containerNames != [ ]
  && lib.all (name: githubRunnerContainers.${name}.runnerNames != [ ]) containerNames
) "GitHub Actionsのランナがありません";
assert lib.assertMsg (
  withoutRerun == [ ]
) "起動し直す対象になっていないランナのサービスがあります: ${lib.concatStringsSep ", " withoutRerun}";
assert lib.assertMsg (
  withoutToken == [ ]
) "登録トークンを発行するサービスを連れて起動しないランナのコンテナがあります: ${lib.concatStringsSep ", " withoutToken}";
assert lib.assertMsg (
  restartedOnSwitch == [ ]
) "設定の適用で再起動されるランナのコンテナがあります: ${lib.concatStringsSep ", " restartedOnSwitch}";
true
