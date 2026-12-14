/**
  証明書の一覧と`holders.json`の中身から、holderごとに持っている鍵とその能力を引く関数を組み立てる。

  型: { certificates, holders } -> { holderNames, keysOf, capabilitiesOf }

  - `certificates`: 公開鍵のJSONの`certificates`を全て繋げたもの
  - `holders`: `holders.json`の`holders`
  - `holderNames`: `holders`に載っているholderの名前の一覧
  - `keysOf holder`: holderが持っている鍵の一覧。
    要素は公開鍵のJSONの`primaryKey`か`subkeys`の要素そのもの
  - `capabilitiesOf holder`: holderが持っている鍵の能力の論理和。
    `{ certify, sign, encrypt, authenticate }`の真偽値

  ファイルを読む`holders.nix`と分けているのは、
  テストで実際の鍵に頼らずに架空の証明書を渡せるようにするため。

  # 載っていないholder

  `holders`に載っていないholderと`null`は、鍵を1つも持っていないものとして扱う。
  鍵を持たない環境をいちいち書かずに済むように。

  # 失効と有効期限

  失効した鍵は持っていないものとして扱う。
  失効した鍵の秘密鍵が端末に残っていても、もう使えないから。
  失効は公開鍵の側の出来事なので、
  `holders.json`から消し忘れていても評価は止めない。

  同じフィンガープリントの鍵が複数の証明書に出てきたら評価を止める。
  古い書き出しと新しい書き出しの両方に同じ鍵があると、
  どちらを使うかによって失効していない古い状態が勝ち、
  失効させた認証の鍵が受け入れられ続けかねないから。

  有効期限は見ない。
  現在時刻と比べる必要があり、純粋な評価では現在時刻を読めないから。
*/
let
  capabilityNames = [
    "certify"
    "sign"
    "encrypt"
    "authenticate"
  ];

  mkHolders =
    { certificates, holders }:
    let
      allKeys = builtins.concatMap (
        certificate: [ certificate.primaryKey ] ++ certificate.subkeys
      ) certificates;

      keysByFingerprint = builtins.listToAttrs (
        map (key: {
          name = key.fingerprint;
          value = key;
        }) allKeys
      );

      duplicatedFingerprints = builtins.filter (
        fingerprint: builtins.length (builtins.filter (key: key.fingerprint == fingerprint) allKeys) > 1
      ) (builtins.attrNames keysByFingerprint);

      noDuplicate =
        duplicatedFingerprints == [ ]
        || throw "同じフィンガープリントの鍵が公開鍵のJSONに複数あります: ${builtins.concatStringsSep ", " duplicatedFingerprints}";

      lookup =
        holder: fingerprint:
        keysByFingerprint.${fingerprint} or (throw "holder `${holder}`の鍵`${fingerprint}`が公開鍵のJSONにありません");

      fingerprintsOf = holder: if holder == null then [ ] else holders.${holder}.keys or [ ];

      keysOf = holder: builtins.filter (key: !key.revoked) (map (lookup holder) (fingerprintsOf holder));

      capabilitiesOf =
        holder:
        let
          keys = keysOf holder;
        in
        builtins.listToAttrs (
          map (name: {
            inherit name;
            value = builtins.any (key: key.capabilities.${name}) keys;
          }) capabilityNames
        );

      holderNames = builtins.attrNames holders;

      # 失効した鍵は`keysOf`で除くので、
      # 書き間違いを見つけるには除く前の全ての鍵を引いておく。
      allLookedUp = builtins.all (
        holder:
        builtins.all (fingerprint: (lookup holder fingerprint) ? fingerprint) (fingerprintsOf holder)
      ) holderNames;
    in
    assert noDuplicate;
    assert allLookedUp;
    {
      inherit
        holderNames
        keysOf
        capabilitiesOf
        ;
    };

  tests =
    let
      mkKey = fingerprint: capabilities: revoked: {
        inherit fingerprint revoked;
        capabilities = {
          certify = false;
          sign = false;
          encrypt = false;
          authenticate = false;
        }
        // capabilities;
      };
      certificates = [
        {
          primaryKey = mkKey "PRIMARY" { certify = true; } false;
          subkeys = [
            (mkKey "ENCRYPT" { encrypt = true; } false)
            (mkKey "SIGN-AUTH" {
              sign = true;
              authenticate = true;
            } false)
            (mkKey "REVOKED-SIGN" { sign = true; } true)
          ];
        }
      ];
      none = {
        certify = false;
        sign = false;
        encrypt = false;
        authenticate = false;
      };
      sample = mkHolders {
        inherit certificates;
        holders = {
          full.keys = [
            "ENCRYPT"
            "SIGN-AUTH"
          ];
          revoked-only.keys = [ "REVOKED-SIGN" ];
          primary-only.keys = [ "PRIMARY" ];
          shared-encrypt.keys = [ "ENCRYPT" ];
        };
      };
    in
    {
      # 持っている鍵の能力を合わせる。
      capabilities =
        sample.capabilitiesOf "full" == {
          certify = false;
          sign = true;
          encrypt = true;
          authenticate = true;
        };
      # 主鍵も他の鍵と同じに扱い、証明書の副鍵まで持っているとは見なさない。
      primary = sample.capabilitiesOf "primary-only" == none // { certify = true; };
      # 失効した鍵は持っていないものとして扱う。
      revoked = sample.keysOf "revoked-only" == [ ] && sample.capabilitiesOf "revoked-only" == none;
      # 載っていないholderは鍵を持っていない。
      unknownHolder = sample.keysOf "unknown" == [ ] && sample.capabilitiesOf "unknown" == none;
      # holderが決まっていない環境も鍵を持っていない。
      nullHolder = sample.keysOf null == [ ] && sample.capabilitiesOf null == none;
      # 公開鍵のJSONに無いフィンガープリントは書き間違いとして評価を止める。
      unknownKey =
        !(builtins.tryEval
          (mkHolders {
            inherit certificates;
            holders.typo.keys = [ "TYPO" ];
          }).holderNames
        ).success;
      # 同じ鍵が複数の書き出しにあれば、どちらを使うかで失効が効かなくなるので評価を止める。
      duplicatedKey =
        !(builtins.tryEval
          (mkHolders {
            certificates = certificates ++ [
              {
                primaryKey = mkKey "OTHER-PRIMARY" { certify = true; } false;
                subkeys = [ (mkKey "REVOKED-SIGN" { sign = true; } false) ];
              }
            ];
            holders = { };
          }).holderNames
        ).success;
    };
in
assert builtins.all (name: tests.${name} || throw "mk-holders.nixのテストが失敗しました: ${name}") (
  builtins.attrNames tests
);
mkHolders
