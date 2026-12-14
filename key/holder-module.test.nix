# `holder-module.nix`が、名前から鍵と能力を引き、
# `holders.json`に無い名前でだけwarningを出すことを確かめる。
#
# 実機の構成は全て`holders.json`に載った名前か`null`なので、
# warningの分岐は評価で通らず、壊れても気付けない。
# 以下を見る。
#
# - 載っている名前では鍵と能力が引けて、warningは出ないこと
# - 載っていない名前ではwarningが出て、鍵を持たないものとして扱うこと
# - `null`ではwarningが出ず、鍵を持たないものとして扱うこと
#
# `holder-module.nix`だけを`lib.evalModules`で読み込み、
# `warnings`のオプションはここで用意する。
{ lib }:
let
  stub = {
    options.warnings = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ ];
    };
  };
  evaluate =
    name:
    (lib.evalModules {
      modules = [
        ./holder-module.nix
        stub
        { local.keyHolder.name = name; }
      ];
    }).config;
  none = {
    certify = false;
    sign = false;
    encrypt = false;
    authenticate = false;
  };

  known = evaluate "bullet";
  unknown = evaluate "no-such-holder";
  unset = evaluate null;
in
assert lib.assertMsg (known.warnings == [ ]) "載っている名前でwarningが出ました";
assert lib.assertMsg (
  known.local.keyHolder.keys != [ ] && known.local.keyHolder.capabilities.authenticate
) "載っている名前で鍵と能力が引けません";
assert lib.assertMsg (
  known.local.keyHolder.keysByHolder.bullet == known.local.keyHolder.keys
) "`keysByHolder`が`keys`と食い違います";
assert lib.assertMsg (
  lib.length unknown.warnings == 1 && lib.hasInfix "no-such-holder" (lib.head unknown.warnings)
) "載っていない名前でwarningが出ません";
assert lib.assertMsg (
  unknown.local.keyHolder.keys == [ ] && unknown.local.keyHolder.capabilities == none
) "載っていない名前が鍵を持っていることになっています";
assert lib.assertMsg (unset.warnings == [ ]) "`null`でwarningが出ました";
assert lib.assertMsg (
  unset.local.keyHolder.keys == [ ] && unset.local.keyHolder.capabilities == none
) "`null`が鍵を持っていることになっています";
true
