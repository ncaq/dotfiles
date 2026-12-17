# `holder-module.nix`が、名前から鍵と能力を引き、
# 載っていない名前でだけwarningを出すことを確かめる。
#
# 実機の構成は全て`holders.json`に載った名前か`null`なので、
# warningの分岐は評価で通らず、壊れても気付けない。
# 以下を見る。
#
# - 載っている名前では鍵と能力が引けて、warningは出ないこと
# - 載っていない名前ではwarningが出て、鍵を持たないものとして扱うこと
# - `null`ではwarningが出ず、鍵を持たないものとして扱うこと
# - `keysByHolder`で自分以外のholderの鍵も引けること
# - `signerFor`が自分の名前で引いた署名の鍵を返し、署名の鍵を持たない名前と`null`では`null`を返すこと
#
# 実際の鍵の運用でテストが変わらないように、
# `mk-holders.nix`で作った架空の証明書を`local.keyHolder.holders`に渡す。
# `holder-module.nix`だけを`lib.evalModules`で読み込み、
# `warnings`のオプションはここで用意する。
{ lib }:
let
  mkKey = fingerprint: capabilities: {
    inherit fingerprint;
    revoked = false;
    created.unix = 0;
    capabilities = {
      certify = false;
      sign = false;
      encrypt = false;
      authenticate = false;
    }
    // capabilities;
  };
  holders = import ./mk-holders.nix {
    certificates = [
      {
        primaryKey = mkKey "PRIMARY" { certify = true; };
        userIds = [
          {
            userId = "owner <owner@example.com>";
            revoked = false;
          }
        ];
        subkeys = [
          (mkKey "AUTH" { authenticate = true; })
          (mkKey "SIGN" { sign = true; })
        ];
      }
    ];
    holders = {
      host.keys = [ "AUTH" ];
      agent.keys = [ "SIGN" ];
    };
  };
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
        {
          local.keyHolder = {
            inherit name holders;
          };
        }
      ];
    }).config;
  none = {
    certify = false;
    sign = false;
    encrypt = false;
    authenticate = false;
  };
  fingerprints = map (key: key.fingerprint);

  signerFingerprints =
    config:
    let
      signer = config.local.keyHolder.signerFor "owner@example.com";
    in
    if signer == null then
      null
    else
      [
        signer.primaryKey.fingerprint
        signer.key.fingerprint
      ];

  known = evaluate "host";
  signing = evaluate "agent";
  unknown = evaluate "no-such-holder";
  unset = evaluate null;
in
assert lib.assertMsg (known.warnings == [ ]) "載っている名前でwarningが出ました";
assert lib.assertMsg (
  fingerprints known.local.keyHolder.keys == [ "AUTH" ]
  && known.local.keyHolder.capabilities == none // { authenticate = true; }
) "載っている名前で鍵と能力が引けません";
assert lib.assertMsg (
  lib.mapAttrs (_: fingerprints) known.local.keyHolder.keysByHolder == {
    host = [ "AUTH" ];
    agent = [ "SIGN" ];
  }
) "`keysByHolder`で全てのholderの鍵が引けません";
assert lib.assertMsg (
  lib.length unknown.warnings == 1 && lib.hasInfix "no-such-holder" (lib.head unknown.warnings)
) "載っていない名前でwarningが出ません";
assert lib.assertMsg (
  unknown.local.keyHolder.keys == [ ] && unknown.local.keyHolder.capabilities == none
) "載っていない名前が鍵を持っていることになっています";
assert lib.assertMsg (
  signerFingerprints signing == [
    "PRIMARY"
    "SIGN"
  ]
) "`signerFor`で署名の鍵を持つholderの鍵が引けません";
assert lib.assertMsg (signerFingerprints known == null) "`signerFor`が署名の鍵を持たないholderで鍵を返しました";
assert lib.assertMsg (signerFingerprints unset == null) "`signerFor`が`null`で鍵を返しました";
assert lib.assertMsg (unset.warnings == [ ]) "`null`でwarningが出ました";
assert lib.assertMsg (
  unset.local.keyHolder.keys == [ ] && unset.local.keyHolder.capabilities == none
) "`null`が鍵を持っていることになっています";
true
