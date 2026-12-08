# `container-socket-activation.nix`が作るproxyの`ExecStart`が、
# 転送先のIPv6アドレスを角括弧で囲まずに書いていることを確かめる。
# `ExecStart`は共通の`socketProxyd`が組み立てるので、
# ここで見られるのは`socketProxyd`自身が角括弧を足していないことまで。
# 呼び出し側が角括弧付きで渡さないことは、`socketProxyd`の`assert`が見る。
#
# `systemd-socket-proxyd`は、角括弧付きの書き方を名前として引いて失敗する。
# 直感に反するので、「直す」つもりで囲むと壊れる。
# 囲んでも評価は通り、中継だけが失敗する。
#
# その`ExecStart`で実際に中継できることは、
# `container-socket-activation.test.nix`がproxyを動かして見ている。
#
# モジュールだけを`lib.evalModules`で読み込み、
# 参照している他のオプションは最小の形で用意する。
{ lib, localLib }:
let
  stub = {
    options = {
      systemd = lib.mkOption {
        type = lib.types.submodule {
          freeformType = lib.types.attrsOf lib.types.anything;
          options = {
            # `ExecStart`の文字列へ埋め込まれるだけなので、ストアのパスに見立てた値で足りる。
            package = lib.mkOption {
              type = lib.types.str;
              default = "/systemd";
            };
            services = lib.mkOption {
              type = lib.types.attrsOf (
                lib.types.submodule {
                  freeformType = lib.types.attrsOf lib.types.anything;
                  # `preStart`はパッケージを文字列へ埋め込む。
                  # オプションとして分けておくと、読まない限り評価されない。
                  # `anything`でまとめて受けると、`serviceConfig`を読むだけでパッケージが要る。
                  options.preStart = lib.mkOption {
                    type = lib.types.lines;
                    default = "";
                  };
                }
              );
              default = { };
            };
          };
        };
        default = { };
      };
      # `nixos-containers.nix`のうち、読むものと書くものだけ。
      containers = lib.mkOption {
        type = lib.types.attrsOf (
          lib.types.submodule {
            options = {
              autoStart = lib.mkOption {
                type = lib.types.bool;
                default = false;
              };
              localAddress6 = lib.mkOption {
                type = lib.types.nullOr lib.types.str;
                default = null;
              };
            };
          }
        );
        default = { };
      };
    };
    # `ExecStart`はパッケージに依らないので、中身は見ない。
    config._module.args.pkgs = { };
  };

  evaluated =
    (lib.evalModules {
      # ホストでは`specialArgs`から届く引数を、モジュールだけを読むここでも渡す。
      specialArgs = { inherit (localLib) hardening; };
      modules = [
        ./container-socket-activation.nix
        ./socket-proxyd.nix
        stub
        {
          containers.demo = {
            localAddress6 = "fd00::2";
            local.socketActivation = {
              label = "Demo";
              port = 8000;
              healthPath = "/";
            };
          };
        }
      ];
    }).config;

  execStart = evaluated.systemd.services.demo-proxy.serviceConfig.ExecStart;
  # 転送先は最後の引数。
  target = lib.last (lib.splitString " " execStart);
in
assert lib.assertMsg (target == "fd00::2:8000") "proxyの`ExecStart`が転送先を角括弧無しで書いていません: ${execStart}";
true
