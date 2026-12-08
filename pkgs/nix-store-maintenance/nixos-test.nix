# ストアのGCと最適化の起動の流れ(`module.nix`)が、意図した形に組み上がっていて、
# 再試行が意図した時にだけ起きて、決まった回数で打ち切られることを確認します。
# どれが崩れても評価とブートは通り、
# GCが動かなくなったり、起動の直後に動いたり、起動し直し続けたりするだけなので、気付きにくいです。
#
# systemd-nspawnのコンテナの中で`module.nix`の実際のユニットを読み込んで確かめます。
# ホストの構成には依らないので、ホストをブートするテストではなくここに置いています。
# 実行するnix-daemonに要る設定は`nixos/core/nix-daemon.nix`に書いてあります。
#
# # 起動の流れ
#
# - GCのタイマーが起動の時には有効にならず、起動からの時間で動くタイマーに任されていること
# - GCが本体の失敗とタイムアウトを再試行から外す指定を、systemdが読み取れていること
# - タイマーを持たない最適化のサービスが、GCから起動できるように定義されていること
#
# タイマーを起動の時に有効にする指定と最適化のサービスは、上流のモジュールが定義しています。
# 上流と合成した結果で決まるので、マシンを動かす前に、マシンの構成を評価した結果で見ます。
# マシンの中で見るのは、systemdが読み取った後でないと分からないものだけです。
#
# GCのユニットが負荷の検査を前処理の先頭に持ち、再試行と打ち切りの設定を持っていることは、
# このモジュールだけで決まるので、`module.test.nix`が見ています。
#
# # 再試行と打ち切り
#
# 本物のGCは負荷が高い時にしか再試行しないので、テストでは再試行が起きません。
# 同じ`retryServiceConfig`を使うサービスを2つ用意して、両方の側を見ます。
#
# 打ち切りは`ExecCondition`で`NRestarts`を比べる仕組みです。
# 効かなければGCが起動し直し続け、
# `NRestarts`の数え方が想定と違えば、検査の回数がずれたり初回から見送られたりします。
# 前処理が必ず失敗するサービスを起動して、以下を見ます。
#
# - 前処理が動く回数が、上限の回数ちょうどである
# - 打ち切られた時に、失敗ではなく見送りで終わる
#
# 本体の失敗は`RestartPreventExitStatus`で再試行から外しています。
# 効かなければ、GCのような重い本体が失敗のたびに繰り返されます。
# 前処理は成功して本体が失敗するサービスを起動して、以下を見ます。
#
# - 前処理が動くのは1回だけである
# - 起動し直されずに、失敗で終わる
#
# `NRestarts`は見送りで終わると0に戻るので、
# 回数はサービスが書き残したファイルの行数で数えます。
{
  lib,
  testers,
  maxAttempts,
}:
let
  retryTests = {
    # 前処理が必ず失敗するサービス。
    retry = {
      name = "nix-store-maintenance-retry-test";
      description = "Exercise the retry limit of the Nix store maintenance";
      preExit = 1;
      mainExit = 0;
    };
    # 前処理は成功して本体が失敗するサービス。
    mainFailure = {
      name = "nix-store-maintenance-main-failure-test";
      description = "Exercise a main process failure of the Nix store maintenance";
      preExit = 0;
      mainExit = 1;
    };
  };
  attemptsOf = test: "/run/${test.name}/attempts";
in
testers.runNixOSTest {
  name = "nix-store-maintenance";

  containers.machine =
    { pkgs, config, ... }:
    let
      mkRetryTest = test: {
        inherit (test) description;
        # 短い間隔で起動し直すので、起動の回数の制限に掛からないようにします。
        # 掛かると打ち切りより先に失敗で止まります。
        unitConfig.StartLimitIntervalSec = 0;
        serviceConfig =
          # 待ち時間を伸ばす指定は、下で間隔を固定するので外します。
          removeAttrs config.local.nixStoreMaintenance.retryServiceConfig [ "RestartMaxDelaySec" ] // {
            Type = "oneshot";
            RuntimeDirectory = test.name;
            # サービスが止まるたびに消されると回数を数えられないので残します。
            RuntimeDirectoryPreserve = true;
            # 負荷の検査の代わりに、動いた回数を書き残します。
            ExecStartPre = [
              (pkgs.writeShellScript "${test.name}-pre" ''
                echo attempt >>"$RUNTIME_DIRECTORY/attempts"
                exit ${toString test.preExit}
              '')
            ];
            ExecStart = pkgs.writeShellScript "${test.name}-main" ''
              exit ${toString test.mainExit}
            '';
            # テストを待たせないように、待ち時間は伸ばさずに1秒にします。
            RestartSec = "1s";
            RestartSteps = 0;
          };
      };
    in
    {
      imports = [ ./module.nix ];
      systemd.services = lib.mapAttrs' (
        _: test: lib.nameValuePair test.name (mkRetryTest test)
      ) retryTests;
    };

  testScript =
    { containers, ... }:
    let
      inherit (containers.machine) systemd;
    in
    # 上流のモジュールがGCのタイマーへ付ける`timers.target`を、外せていることを見ます。
    assert lib.assertMsg (
      systemd.timers.nix-gc.wantedBy == [ ]
    ) "GCのタイマーが起動の時に有効になります: ${toString systemd.timers.nix-gc.wantedBy}";
    # 最適化はタイマーを持たせないために`automatic`を偽にしています。
    # それでもサービスが定義されていて、無効になっていないことを見ます。
    # 無効なサービスもユニットの一覧には残るので、一覧にあるかではなく`enable`を見ます。
    assert lib.assertMsg (systemd.services.nix-optimise.enable or false) "最適化のサービスが定義されていないか、無効になっています";
    # python
    ''
      import datetime

      def unit_property(unit, name):
          return machine.succeed(f"systemctl show --property={name} --value {unit}").strip()

      def wait_until_stopped(unit):
          # 起動し直す合間は`activating`なので、止まったままになるのは終わった時だけです。
          # 失敗で止まった時も待ち終えて、後の検査で分かりやすく落とします。
          machine.wait_until_succeeds(
              f"systemctl show --property=ActiveState --value {unit} | grep --line-regexp --extended-regexp 'inactive|failed'",
              timeout=datetime.timedelta(seconds=60),
          )
          # 再試行が止まっていなければ、この後も起動し直して回数が増えます。
          machine.sleep(duration=datetime.timedelta(seconds=3))

      machine.wait_for_unit("multi-user.target")

      with subtest("起動の流れ"):
          machine.succeed("systemctl is-active nix-gc-after-boot.timer")
          # タイマーが起動する相手。systemdが読み取った後の値で見ます。
          after_boot_unit = unit_property("nix-gc-after-boot.timer", "Unit")
          assert after_boot_unit == "nix-gc.timer", after_boot_unit

          # 本体の失敗とタイムアウトを再試行から外す指定。
          # systemdが読み取った後の値で見ます。シグナルは`SIG`を除いた名前で返ります。
          gc_restart_prevent = unit_property("nix-gc.service", "RestartPreventExitStatus").split()
          for expected in ["1", "255", "TERM", "KILL"]:
              assert expected in gc_restart_prevent, (expected, gc_restart_prevent)

      with subtest("再試行の打ち切り"):
          machine.succeed("systemctl start --no-block ${retryTests.retry.name}.service")
          wait_until_stopped("${retryTests.retry.name}.service")
          retry_attempts = int(machine.succeed("wc --lines < ${attemptsOf retryTests.retry}").strip())
          assert retry_attempts == ${toString maxAttempts}, retry_attempts
          # 失敗で終わった時は`failed`になります。
          retry_state = unit_property("${retryTests.retry.name}.service", "ActiveState")
          assert retry_state == "inactive", retry_state

      with subtest("本体の失敗は再試行しない"):
          machine.succeed("systemctl start --no-block ${retryTests.mainFailure.name}.service")
          wait_until_stopped("${retryTests.mainFailure.name}.service")
          main_failure_attempts = int(
              machine.succeed("wc --lines < ${attemptsOf retryTests.mainFailure}").strip()
          )
          assert main_failure_attempts == 1, main_failure_attempts
          main_failure_state = unit_property("${retryTests.mainFailure.name}.service", "ActiveState")
          assert main_failure_state == "failed", main_failure_state
          main_failure_restarts = unit_property("${retryTests.mainFailure.name}.service", "NRestarts")
          assert main_failure_restarts == "0", main_failure_restarts
    '';
}
