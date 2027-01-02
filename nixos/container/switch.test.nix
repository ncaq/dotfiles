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
  # サービスとソケットに共通の、依存を書くオプション。
  dependencyOptions = {
    requires = listOption;
    requisite = listOption;
    bindsTo = listOption;
    partOf = listOption;
    requiredBy = listOption;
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
    # nixpkgsのユニットのうち、`switch.nix`が読むものと書くものだけ。既定値も揃える。
    systemd = {
      services = lib.mkOption {
        type = lib.types.attrsOf (
          lib.types.submodule {
            options = dependencyOptions // {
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
      sockets = lib.mkOption {
        type = lib.types.attrsOf (lib.types.submodule { options = dependencyOptions; });
        default = { };
      };
    };
  };
  evaluate =
    systemd:
    (lib.evalModules {
      modules = [
        ./switch.nix
        stub
        {
          containers.demo = { };
          inherit systemd;
        }
      ];
    }).config;
  failuresOf =
    systemd: map (a: a.message) (lib.filter (a: !a.assertion) (evaluate systemd).assertions);
  failures = services: failuresOf { inherit services; };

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
  # インスタンスに専用の定義が無ければ、テンプレートの定義で動く。
  template = failures (requiring "setup@demo.service" // { "setup@" = { }; });
  # 専用の定義があれば、テンプレートの定義は見ない。
  instance = failures (
    requiring "setup@demo.service"
    // {
      "setup@".stopIfChanged = false;
      "setup@demo" = { };
    }
  );
  # 切り替えは、サービスを最初に止める時に、同じ名前のソケットも止める。
  socket = failuresOf {
    services = requiring "setup.socket" // {
      setup = { };
    };
    sockets.setup = { };
  };
  # ソケットの対応するサービスは止められなくても、ソケットが必要とする相手が止まる。
  behindSocket = failuresOf {
    services = requiring "ready.socket" // {
      ready.stopIfChanged = false;
      setup = { };
    };
    sockets.ready.requires = [ "setup.service" ];
  };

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
    restartedTemplate = requiring "setup@demo.service" // {
      "setup@".stopIfChanged = false;
    };
    restartedInstance = requiring "setup@demo.service" // {
      "setup@" = { };
      "setup@demo".stopIfChanged = false;
    };
    unrelated.setup = { };
    # 構成で定義していないもの。
    otherUnits."container@demo".requires = [
      "upstream.socket"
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
  # 対応するサービスが最初に止められないソケットは、止められない。
  allowedSockets = {
    socketOfRestarted = {
      services = requiring "setup.socket" // {
        setup.stopIfChanged = false;
      };
      sockets.setup = { };
    };
    # テンプレートのインスタンスのソケットは、サービスと一緒には止められない。
    instanceSocket = {
      services = requiring "setup@demo.socket" // {
        "setup@" = { };
      };
      sockets."setup@demo" = { };
    };
  };
  wronglyRejected = lib.filterAttrs (_: messages: messages != [ ]) (
    lib.mapAttrs (_: failures) allowed // lib.mapAttrs (_: failuresOf) allowedSockets
  );

  # 止めるものとして、`unit`だけを挙げているか。
  names = unit: result: lib.length result == 1 && lib.hasInfix ": ${unit}。" (lib.head result);
  namesSetup = names "setup.service";
  inherit ((evaluate { }).systemd) services;
in
assert lib.assertMsg (lib.all namesSetup (
  lib.attrValues direct
)) "必要とするサービスが最初に止められても止めません: ${builtins.toJSON direct}";
assert lib.assertMsg (namesSetup reverse) "`requiredBy`で宣言した依存を見ていません: ${builtins.toJSON reverse}";
assert lib.assertMsg (namesSetup indirect) "間にサービスを挟んだ依存を見ていません: ${builtins.toJSON indirect}";
assert lib.assertMsg (namesSetup remaining)
  "終わった後も動いている扱いのoneshotを見ていません: ${builtins.toJSON remaining}";
assert lib.assertMsg (names "setup@.service" template)
  "テンプレートの定義で動くインスタンスを見ていません: ${builtins.toJSON template}";
assert lib.assertMsg (names "setup@demo.service" instance)
  "インスタンスに専用の定義があるのに、それを見ていません: ${builtins.toJSON instance}";
assert lib.assertMsg (names "setup.socket" socket)
  "サービスと一緒に止められるソケットを見ていません: ${builtins.toJSON socket}";
assert lib.assertMsg (namesSetup behindSocket) "ソケットを挟んだ依存を見ていません: ${builtins.toJSON behindSocket}";
assert lib.assertMsg (
  wronglyRejected == { }
) "最初に止められないサービスで検査が落ちました: ${builtins.toJSON wronglyRejected}";
assert lib.assertMsg (
  !services."container@demo".stopIfChanged && !services.systemd-machined.stopIfChanged
) "コンテナかmachinedが、切り替えの最初に止められます";
true
