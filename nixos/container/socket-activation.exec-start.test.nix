# `socket-activation.nix`が作るproxyの`ExecStart`が、
# 転送先のIPv6アドレスを角括弧で囲まずに書いていることを確かめる。
# `ExecStart`は共通の`socketProxyd`が組み立てるので、
# ここで見られるのは`socketProxyd`自身が角括弧を足していないことまで。
# 呼び出し側が角括弧付きで渡さないことは、`socketProxyd`の`assert`が見る。
#
# 角括弧で囲まない書き方は直感に反するので「直す」つもりで囲みやすいが、
# 囲んでも評価は通り、中継だけが失敗する。
#
# その`ExecStart`で実際に中継できることは、
# `socket-activation.test.nix`がproxyを動かして見ている。
{ lib, localLib }:
let
  stub = {
    options = {
      assertions = lib.mkOption {
        type = lib.types.listOf lib.types.unspecified;
        default = [ ];
      };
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
      specialArgs = { inherit (localLib) hardening; };
      modules = [
        ./socket-activation.nix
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
