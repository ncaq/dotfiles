# `tailscale-serve.nix`が、2つの属性が同じServiceを指していると評価を止めることを確かめる。
#
# 実機の宣言に重複は無いので、
# 検査が働かなくなっても評価は通ったまま、片方の公開だけが静かに消える。
{ lib, localLib }:
let
  stub.options =
    lib.genAttrs [ "services" "systemd" ] (
      _:
      lib.mkOption {
        type = lib.types.unspecified;
      }
    )
    // {
      assertions = lib.mkOption {
        type = lib.types.listOf lib.types.unspecified;
        default = [ ];
      };
    };
  failures =
    services:
    map (a: a.message) (
      lib.filter (a: !a.assertion)
        (lib.evalModules {
          specialArgs = {
            inherit localLib;
            inherit (localLib) hardening;
            # コマンドの中身は見ない。
            pkgs = { };
          };
          modules = [
            ./tailscale-serve.nix
            stub
            { local.tailscaleServe = { inherit services; }; }
          ];
        }).config.assertions
    );
  serviceOf = service: port: {
    inherit service port;
    label = "Example";
  };

  distinct = failures {
    web = serviceOf "svc:web" 8000;
    ssh = serviceOf "svc:ssh" 2222;
  };
  duplicated = failures {
    web = serviceOf "svc:same" 8000;
    ssh = serviceOf "svc:same" 2222;
    other = serviceOf "svc:other" 9000;
  };
in
assert lib.assertMsg (distinct == [ ]) "重複の無い宣言で検査が落ちました: ${toString distinct}";
assert lib.assertMsg (
  lib.length duplicated == 1 && lib.hasInfix "svc:same (ssh, web)" (lib.head duplicated)
) "同じServiceを指す2つの属性を挙げて止めません: ${builtins.toJSON duplicated}";
true
