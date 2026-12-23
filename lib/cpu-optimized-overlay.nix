/**
  特定パッケージをCPUモデル固有の最適化フラグでビルドさせるoverlay。
*/
cpuName: _final: prev:
let
  cpuTargets =
    assert prev.lib.assertMsg (cpuName != null) "cpuName must be provided";
    import ./cpu-targets.nix { inherit (prev) lib; };
  cflags = cpuTargets.cflagsFor cpuName;
  rustflags = cpuTargets.rustflagsFor cpuName;

  appendEnv =
    old: name: extra:
    toString (old.env.${name} or "") + " " + builtins.concatStringsSep " " extra;

  # `override { stdenv = ...; }`を受け付けるパッケージだけそちらで差し替えることはしない。
  # `pkgs.emacs`のように`override`の形が変則的で、
  # `builtins.functionArgs`が通らないケースがあるため、
  # 全件`overrideAttrs`に統一して安定性を取っている。
  optimize =
    drv:
    drv.overrideAttrs (old: {
      env = (old.env or { }) // {
        # nixpkgsの`cc-wrapper`がGCC系の全てのフロントエンド
        # (`gcc`、`g++`、`cpp`、`gfortran`、`gnat`、`gdc`、`gccgo`など)に共通で付けるので、
        # C、C++、Objective-C、Fortran、Ada、D、Goなどをまとめてカバーする。
        # Clang系の`cc-wrapper`も同じ変数を読むのでLLVMビルドも追従する。
        #
        # DMDやLDCのような非GCC系のDの実装、Goの`gc`コンパイラ、Nim、Zigは対象外にしている。
        # そこまでCPU最適化したいパッケージが今はあまりなく、
        # 共通の最適化の仕組みの状況もよく分からないため。
        NIX_CFLAGS_COMPILE = appendEnv old "NIX_CFLAGS_COMPILE" cflags;
        # nixpkgsの`rustc-wrapper`がrustcの呼び出しの末尾に足す変数で、
        # `NIX_CFLAGS_COMPILE`とcc-wrapperの関係に対応する。
        # cargo経由でもcargoが内部で叩くrustcが結局wrapper越しになるため、
        # cargoの`RUSTFLAGS`/`CARGO_BUILD_RUSTFLAGS`が排他規則で潰し合っても影響を受けない。
        # cargoの`release` profileの`opt-level=3`等もそのまま尊重される。
        NIX_RUSTFLAGS = appendEnv old "NIX_RUSTFLAGS" rustflags;
      };
    });

  # バリアントが複数あるパッケージは、基本的なバリアントを全て列挙する。
  # 使うバリアントを変えた時に最適化が漏れないようにするためで、
  # 参照しなければビルドされないので列挙するだけなら負担は無い。
  packages = [
    "alacritty"
    "alacritty-graphics"
    "emacs"
    "emacs-gtk"
    "emacs-nox"
    "emacs-pgtk"
  ];
in
# 既存のderivationと同じ名前で上書きするので、利用側の参照先を変えずに済む。
prev.lib.genAttrs packages (name: optimize prev.${name})
