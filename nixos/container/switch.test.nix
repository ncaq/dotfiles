# `switch.nix`の検査が、コンテナを切り替えの最初に止めるサービスで落ちて、
# 止めないサービスでは落ちないことを確かめる。
#
# 実機の宣言は正しいので、
# 検査が働かなくなっても評価は通ったまま気付けない。
# 切り替えの間も古いコンテナが動き続けることは、`socket-forward.test.nix`が動かして確かめる。
{ lib }:
let
  listOption = lib.mkOption {
    type = lib.types.listOf lib.types.str;
    default = [ ];
  };
  boolOption =
    default:
    lib.mkOption {
      type = lib.types.bool;
      inherit default;
    };
  stub.options = {
    assertions = lib.mkOption {
      type = lib.types.listOf lib.types.unspecified;
      default = [ ];
    };
    containers = lib.mkOption {
      type = lib.types.attrsOf lib.types.unspecified;
      default = { };
    };
    # nixpkgsのサービスのうち、`switch.nix`が読むものと書くものだけ。既定値も揃える。
    systemd.services = lib.mkOption {
      type = lib.types.attrsOf (
        lib.types.submodule {
          options = {
            requires = listOption;
            requisite = listOption;
            bindsTo = listOption;
            partOf = listOption;
            requiredBy = listOption;
            restartIfChanged = boolOption true;
            reloadIfChanged = boolOption false;
            stopIfChanged = boolOption true;
            serviceConfig = lib.mkOption {
              type = lib.types.attrsOf lib.types.unspecified;
              default = { };
            };
          };
        }
      );
      default = { };
    };
  };
  evaluate =
    services:
    (lib.evalModules {
      modules = [
        ./switch.nix
        stub
        {
          containers.demo = { };
          systemd = { inherit services; };
        }
      ];
    }).config;
  failures =
    services: map (a: a.message) (lib.filter (a: !a.assertion) (evaluate services).assertions);

  requiring = unit: { "container@demo".requires = [ unit ]; };
  # 依存の種類ごとに、既定のままのサービスを必要とさせる。
  direct = lib.genAttrs [ "requires" "requisite" "bindsTo" "partOf" ] (
    kind:
    failures {
      "container@demo".${kind} = [ "setup.service" ];
      setup = { };
    }
  );
  reverse = failures { setup.requiredBy = [ "container@demo.service" ]; };
  # 間のサービスが切っていても、その先が止まれば連れて止まる。
  indirect = failures (
    requiring "ready.service"
    // {
      ready = {
        stopIfChanged = false;
        bindsTo = [ "setup.service" ];
      };
      setup = { };
    }
  );
  remaining = failures (
    requiring "setup.service"
    // {
      setup.serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
      };
    }
  );

  # どれも最初には止められないので、落ちない。
  allowed = {
    restarted = requiring "setup.service" // {
      setup.stopIfChanged = false;
    };
    skipped = requiring "setup.service" // {
      setup.restartIfChanged = false;
    };
    reloaded = requiring "setup.service" // {
      setup.reloadIfChanged = true;
    };
    transient = requiring "setup.service" // {
      setup.serviceConfig.Type = "oneshot";
    };
    unrelated.setup = { };
    # サービスではないものと、このリポジトリで定義していないもの。
    otherUnits."container@demo".requires = [
      "demo.socket"
      "upstream.service"
    ];
    containerNotRestarted = {
      "container@demo" = {
        restartIfChanged = false;
        requires = [ "setup.service" ];
      };
      setup = { };
    };
  };
  wronglyRejected = lib.filterAttrs (_: messages: messages != [ ]) (
    lib.mapAttrs (_: failures) allowed
  );

  namesSetup = result: lib.length result == 1 && lib.hasInfix ": setup。" (lib.head result);
  inherit ((evaluate { }).systemd) services;
in
assert lib.assertMsg (lib.all namesSetup (
  lib.attrValues direct
)) "必要とするサービスが最初に止められても止めません: ${builtins.toJSON direct}";
assert lib.assertMsg (namesSetup reverse) "`requiredBy`で宣言した依存を見ていません: ${builtins.toJSON reverse}";
assert lib.assertMsg (namesSetup indirect) "間にサービスを挟んだ依存を見ていません: ${builtins.toJSON indirect}";
assert lib.assertMsg (namesSetup remaining)
  "終わった後も動いている扱いのoneshotを見ていません: ${builtins.toJSON remaining}";
assert lib.assertMsg (
  wronglyRejected == { }
) "最初に止められないサービスで検査が落ちました: ${builtins.toJSON wronglyRejected}";
assert lib.assertMsg (
  !services."container@demo".stopIfChanged && !services.systemd-machined.stopIfChanged
) "コンテナかmachinedが、切り替えの最初に止められます";
true
