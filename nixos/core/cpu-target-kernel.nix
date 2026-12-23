/**
  LinuxカーネルをCPUモデル固有の最適化Kconfigでビルドさせるoverlayを登録するモジュール。
  `cpu-target.nix`の`local.cpuTarget`が設定されているホストでだけ有効になる。

  通常のパッケージ向けの`lib/cpu-optimized-overlay.nix`は`NIX_CFLAGS_COMPILE`を、
  `cc-wrapper`経由でコンパイラに渡す方式で、
  これはLinuxカーネルには効かない。
  カーネルの`kbuild`は`KBUILD_CFLAGS`を独自に組み立てており、
  `cc-wrapper`の環境変数を意図的に参照しないため。

  代わりにXanModが取り込んでいる`graysky2/kernel_compiler_patch`相当の、
  CPU選択用Kconfigシンボル(`MZEN4`/`MZEN5`等)を有効化する。
  Kconfigによる選択は`-march=znver*`の付与に加えて、
  `X86_L1_CACHE_SHIFT`等のキャッシュライン定数や、
  Cソース内の`#ifdef CONFIG_*`分岐にも整合性を持って反映される。
*/
{
  lib,
  config,
  localLib,
  ...
}:
let
  cpuName = config.local.cpuTarget;
  # `cpuName`が`null`のホストでは評価できないが、
  # 使うのは下の`mkIf`で`cpuName`が`null`でない時だけ登録するoverlayの中だけなので、評価されない。
  kernelOption = localLib.cpuTargets.kernelOptionFor cpuName;
  overlay =
    _final: prev:
    let
      # `linux_xanmod.override { structuredExtraConfig = ...; }`は使えない。
      # `xanmod-kernels.nix`内部で`structuredExtraConfig`が固定的に組み立てられた後、
      # `args.argsOverride`で`//`マージされる構造のため、
      # そこに上書きを差し込むとXanModが設定した数十項目の既定値を破壊してしまう。
      #
      # `kernelPatches`の各要素に含まれる`structuredExtraConfig`は、
      # `generic.nix`の`structuredConfigFromPatches`を経由してmodule評価でマージされるので、
      # 既存設定を破壊せずに追加の設定だけを足せる。
      optimize =
        kernel:
        kernel.override (oldArgs: {
          kernelPatches = (oldArgs.kernelPatches or [ ]) ++ [
            {
              name = "cpu-optimized-${kernelOption}";
              patch = null;
              structuredExtraConfig = with prev.lib.kernel; {
                # XanModのデフォルトである`GENERIC_CPU`(x86-64-v1)を外し、
                # CPUモデル固有の最適化オプションを有効化する。
                # `mkForce`を使うのは、
                # XanModの`xanmod-kernels.nix`が`mkOverride 60`で多数の値を設定しており、
                # デフォルト優先度(100)では負けるため。
                GENERIC_CPU = prev.lib.mkForce no;
                ${kernelOption} = prev.lib.mkForce yes;
              };
            }
          ];
        });

      # CPUを選ぶKconfigのシンボルは取り込んでいるパッチごとに異なるので、
      # 使う可能性があり設定が容易な、XanModのパッチ系統のカーネルだけを対象にする。
      # パッチ系統を共有するカーネルは全て同じ方法で最適化できるので、
      # 新たな派生カーネルが増えたらここに追加する。
      targetKernels = [
        "linux_xanmod"
        "linux_xanmod_server"
      ];

      optimizedKernels = prev.lib.genAttrs targetKernels (
        name: optimize prev.linuxKernel.kernels.${name}
      );

      optimizedPackages = prev.lib.mapAttrs (_: prev.linuxKernel.packagesFor) optimizedKernels;
    in
    {
      linuxKernel = prev.linuxKernel // {
        kernels = prev.linuxKernel.kernels // optimizedKernels;
        packages = prev.linuxKernel.packages // optimizedPackages;
      };
    };
in
{
  config = lib.mkIf (cpuName != null) {
    nixpkgs.overlays = [ overlay ];
  };
}
