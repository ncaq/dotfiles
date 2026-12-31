# ストアのGCと最適化の起動の流れ(`module.nix`)が、意図した形に組み上がっていて、
# 再試行が意図した時にだけ起きて、決まった回数で打ち切られることを確認します。
# どれが崩れても評価とブートは通り、
# GCが動かなくなったり、起動の直後に動いたり、起動し直し続けたりするだけなので、気付きにくいです。
#
# GCのユニットが負荷の検査を前処理の先頭に持ち、再試行と打ち切りの設定を持っていることは、
# このモジュールだけで決まるので、`module.test.nix`が見ています。
{
  lib,
  localLib,
  testers,
  maxAttempts,
}:
let
  # 本物のGCは負荷が高い時にしか再試行しないので、テストでは再試行が起きません。
  # 同じ`retryServiceConfig`を使うサービスを2つ用意して、両方の側を見ます。
  retryTests = {
    # 前処理が必ず失敗するサービス。
    # 打ち切りは`ExecCondition`で`NRestarts`を比べる仕組みです。
    # 効かなければGCが起動し直し続け、
    # `NRestarts`の数え方が想定と違えば、検査の回数がずれたり初回から見送られたりします。
    # 前処理が動く回数が上限の回数ちょうどで、失敗ではなく見送りで終わることを見ます。
    retry = {
      name = "nix-store-maintenance-retry-test";
      description = "Exercise the retry limit of the Nix store maintenance";
      preExit = 1;
      mainExit = 0;
    };
    # 前処理は成功して本体が失敗するサービス。
    # 本体の失敗は`RestartPreventExitStatus`で再試行から外しています。
    # 効かなければ、GCのような重い本体が失敗のたびに繰り返されます。
    # 前処理が動くのは1回だけで、起動し直されずに失敗で終わることを見ます。
    mainFailure = {
      name = "nix-store-maintenance-main-failure-test";
      description = "Exercise a main process failure of the Nix store maintenance";
      preExit = 0;
      mainExit = 1;
    };
  };
  # `NRestarts`は見送りで終わると0に戻るので、
  # 回数はサービスが書き残したファイルの行数で数えます。
  attemptsOf = test: "/run/${test.name}/attempts";
in
testers.runNixOSTest {
  name = "nix-store-maintenance";
  extraPythonPackages = localLib.nixosTestScript.supportPackages;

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
    localLib.nixosTestScript.fromFile ./nixos-test.py {
      symbols = [
        "machine"
        "subtest"
      ];
      args = {
        retry_unit = "${retryTests.retry.name}.service";
        retry_attempts_file = attemptsOf retryTests.retry;
        main_failure_unit = "${retryTests.mainFailure.name}.service";
        main_failure_attempts_file = attemptsOf retryTests.mainFailure;
        max_attempts = maxAttempts;
      };
    };
}
