/**
  ホストのCPUモデルを宣言し、登録済みなら最適化overlayを適用するモジュール。
  カーネル向けの最適化overlayは`cpu-target-kernel.nix`が適用する。

  `local.cpuTarget`に`/proc/cpuinfo`の`model name`文字列をそのまま設定する。
  `lib/cpu-targets.nix`の`targets`に登録されているCPUのみを`enum`で受け付け、
  未登録のCPU名をうっかり書いた際にはモジュール評価時にエラーで弾く。

  defaultの`null`では何も適用されないため、
  未対応CPUのホストは何も書かなくてよい。
  ただし`cpuCores`や`cpuThreads`や`cpuBudgetThreads`を前提にするモジュール(beesなど)を使うホストでは、
  CPUを登録した上で`cpuTarget`を設定する必要がある。

  # 最適化なしの構成

  `system.build.toplevelWithoutCpuOptimizedPackages`に、
  `local.cpuOptimizedPackages`を切った構成のtoplevelを置く。
  `.github/workflows/nvd-diff.yml`はGitHubホステッドのランナで比べるので、
  キャッシュに無いものはそのランナでビルドする。
  最適化したパッケージはランナのCPUが持たない命令を含み得て、
  そのパッケージ自身のビルドや、
  それを実行する別のderivationのビルドがSIGILLで落ちる。
  今の対象のEmacsとalacrittyは、
  最適化なしだとスタンドアロンのhome-managerの構成のものと同じになり、
  CIがビルドしてキャッシュに載せている。
  名前もバージョンも同じなので、nvdの比較にもほとんど影響しない。

  カーネルは最適化したまま残す。
  ビルドの途中で実行されることは無く、
  最適化なしのものはどこでもビルドしていないのでキャッシュに無いため。

  作り方は`nixos-rebuild build-vm`の`system.build.vm`と同じ`extendModules`で、
  要求された時だけ評価されるので、
  `toplevel`だけを見るCIの評価の重さは変わらない。
*/
{
  lib,
  config,
  extendModules,
  localLib,
  ...
}:
let
  inherit (localLib) cpuTargets;
  cpuTarget = config.local.cpuTarget;
  # 1物理コア分のスレッドはOSやその他プロセスのために空けておく。
  # コアごとのスレッド数が揃っているとは限らないので、
  # 割り切れない時は安全のため切り上げる。
  # `cpuThreads`が`null`のホストでは使われないので評価されない。
  reservedThreads = (config.local.cpuThreads + config.local.cpuCores - 1) / config.local.cpuCores;
  # 最適化したパッケージを最適化なしに戻した構成。
  withoutCpuOptimizedPackages = extendModules {
    modules = [ { local.cpuOptimizedPackages = false; } ];
  };
in
{
  options.local = {
    cpuTarget = lib.mkOption {
      type = lib.types.nullOr (lib.types.enum (builtins.attrNames cpuTargets.targets));
      default = null;
      example = "AMD Ryzen 9 9950X3D 16-Core Processor";
      description = ''
        `/proc/cpuinfo`の`model name`文字列をそのまま指定する。
        `lib/cpu-targets.nix`に登録されているCPUモデルのみ指定可能。
        未登録のCPUを使うホストは`null`のままにする。
      '';
    };

    cpuOptimizedPackages = lib.mkOption {
      type = lib.types.bool;
      default = cpuTarget != null;
      defaultText = lib.literalMD ''
        `cpuTarget`が`null`でなければ`true`。
      '';
      description = ''
        `lib/cpu-optimized-overlay.nix`が対象にするパッケージを、
        `cpuTarget`向けに最適化するか。
        カーネルはこのオプションに関わらず`cpuTarget`で最適化する。
      '';
    };

    cpuCores = lib.mkOption {
      type = lib.types.nullOr lib.types.ints.positive;
      default = if cpuTarget == null then null else cpuTargets.targets.${cpuTarget}.cores;
      defaultText = lib.literalMD ''
        `cpuTarget`の物理コア数。
        `cpuTarget`が`null`なら`null`。
      '';
      description = ''
        ホストの物理コア数。
        SMTで論理スレッドを増やしても速くならない処理の並列度など、
        物理コアの数が欲しい箇所の単一の出典として使う。
        `cpuTarget`未登録のホストでは`null`になるため、
        この値を使う側は`cpuTarget`が設定済みであることを前提にする。
      '';
    };

    cpuThreads = lib.mkOption {
      type = lib.types.nullOr lib.types.ints.positive;
      default = if cpuTarget == null then null else cpuTargets.targets.${cpuTarget}.threads;
      defaultText = lib.literalMD ''
        `cpuTarget`の論理スレッド数。
        `cpuTarget`が`null`なら`null`。
      '';
      description = ''
        ホストの全論理スレッド数(SMT込み、`nproc`相当)。
        負荷の目安など、
        予約分を引かないCPU全体の量が欲しい箇所の単一の出典として使う。
        `cpuTarget`未登録のホストでは`null`になるため、
        この値を使う側は`cpuTarget`が設定済みであることを前提にする。
      '';
    };

    cpuBudgetThreads = lib.mkOption {
      type = lib.types.nullOr lib.types.ints.positive;
      default =
        if config.local.cpuThreads == null then null else config.local.cpuThreads - reservedThreads;
      defaultText = lib.literalMD ''
        `cpuThreads`から予約分(1物理コア分のスレッドを切り上げた数)を引いた値。
        `cpuThreads`が`null`なら`null`。
      '';
      description = ''
        CIジョブやテストVMなどに割り当ててよいスレッド数。
        全論理スレッドからOSや他プロセス用の予約分を引いた値で、
        ビルド並列度やコンテナのCPU割り当て量の単一の出典として使う。
        `cpuTarget`未登録のホストでは`null`になるため、
        この値を使う側は`cpuTarget`が設定済みであることを前提にする。
      '';
    };
  };

  config = lib.mkMerge [
    (lib.mkIf config.local.cpuOptimizedPackages {
      nixpkgs.overlays = [
        (localLib.cpuOptimizedOverlay cpuTarget)
      ];
    })
    {
      system.build.toplevelWithoutCpuOptimizedPackages =
        withoutCpuOptimizedPackages.config.system.build.toplevel;
    }
  ];
}
