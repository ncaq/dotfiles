# `module.nix`がGCのユニットへ入れる設定を確かめる。
#
# 負荷の検査が外れても、再試行と打ち切りの設定が外れても、評価とブートは通る。
# GCがホストを使っている最中に動いたり、起動し直し続けたりするだけなので、気付きにくい。
#
# 再試行と打ち切りの振る舞いと、上流のモジュールと合成して決まるタイマーと最適化のサービスは、
# `nixos-test.nix`が見ている。
{ lib }:
let
  # ストアのパスとして文字列へ埋め込まれるだけなので、derivationに見立てた値で足りる。
  fakePackage = name: {
    type = "derivation";
    outPath = "/${name}";
  };

  stub = {
    options = {
      # `module.nix`が入れる設定を受けるだけ。
      nix = lib.mkOption {
        type = lib.types.anything;
        default = { };
      };
      systemd = lib.mkOption {
        type = lib.types.submodule {
          freeformType = lib.types.attrsOf lib.types.anything;
          options = {
            package = lib.mkOption {
              type = lib.types.raw;
              default = fakePackage "systemd";
            };
            services = lib.mkOption {
              type = lib.types.attrsOf (
                lib.types.submodule {
                  freeformType = lib.types.attrsOf lib.types.anything;
                  options.serviceConfig = lib.mkOption {
                    type = lib.types.submodule {
                      freeformType = lib.types.attrsOf lib.types.anything;
                      # `ExecStartPre`だけは実機と同じく、リストの定義を合成できる型で持つ。
                      # `anything`のままだとリストの定義を2つ合成できず、並ぶ順を確かめられない。
                      options.ExecStartPre = lib.mkOption {
                        type = lib.types.listOf lib.types.str;
                        default = [ ];
                      };
                    };
                    default = { };
                  };
                }
              );
              default = { };
            };
          };
        };
        default = { };
      };
    };
    # `module.nix`は、稼働中のsystemdに合わせて上書きしたパッケージからコマンドを引く。
    config._module.args.pkgs.nix-store-maintenance.override = _: fakePackage "nix-store-maintenance";
  };

  # ホストごとの前処理に見立てたもの。
  hostPreStart = "/host-pre-start";

  evaluated =
    (lib.evalModules {
      modules = [
        # `module.nix`より前に並べる。
        # 後ろに並べると、順序の指定が無くても`module.nix`の定義が先に来て、指定が外れたことに気付けない。
        { systemd.services.nix-gc.serviceConfig.ExecStartPre = [ hostPreStart ]; }
        ./module.nix
        stub
      ];
    }).config;

  gc = evaluated.systemd.services.nix-gc.serviceConfig;
  gcCondition = lib.toList gc.ExecCondition;

  show = builtins.toJSON;
in
assert lib.assertMsg (
  gc.ExecStartPre == [
    "/nix-store-maintenance/bin/nix-store-maintenance-condition"
    hostPreStart
  ]
) "負荷の検査がホストごとの前処理より先に並んでいません: ${show gc.ExecStartPre}";
assert lib.assertMsg (
  lib.length gcCondition == 1
  && lib.hasInfix "nix-store-maintenance-retry-limit" (lib.head gcCondition)
) "GCの`ExecCondition`が再試行の打ち切りだけになっていません: ${show gcCondition}";
assert lib.assertMsg (gc.Restart == "on-failure") "GCが失敗した時に起動し直す設定になっていません: ${show gc.Restart}";
assert lib.assertMsg (gc.RestartSteps == 3) "GCの待ち時間を伸ばす段数が違います: ${show gc.RestartSteps}";
true
