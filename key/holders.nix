/**
  鍵の秘密鍵を持っている環境(holder)ごとに、持っている鍵とその能力を引く。

  型: { holderNames, keysOf, capabilitiesOf }

  - `holderNames`: `holders.json`に載っているholderの名前の一覧
  - `keysOf holder`: holderが持っている鍵の一覧。
    要素は公開鍵のJSONの`primaryKey`か`subkeys`の要素そのもの
  - `capabilitiesOf holder`: holderが持っている鍵の能力の論理和。
    `{ certify, sign, encrypt, authenticate }`の真偽値

  モジュールからは直接読まずに、
  `holder-module.nix`の`local.keyHolder`オプションを通して使う。

  # 何をどこに書くか

  `holders.json`には、どのholderがどの鍵を持っているかだけを、鍵のフィンガープリントで書く。
  鍵の能力や失効の状態は書かずに、
  同じディレクトリの`*-public-key.json`とフィンガープリントで突き合わせて求める。
  `*-public-key.json`は`gpg-earendel`が公開鍵から生成したものなので、
  同じことを手で二重に書いて食い違うのを避けるため。

  主鍵か副鍵か、どの証明書の鍵かは問わない。
  主鍵をオフラインに置くのは今の1つの証明書の運用で、
  主鍵を端末に置くことも、主鍵ごと切り離した別の証明書を端末に置くこともあり得るので、
  ファイルの形には焼き付けない。
  主鍵を持っていても、その証明書の副鍵まで持っているとは見なさない。
  副鍵の秘密鍵は別々に配れるので、持っている鍵は1つずつ書く。

  # holderの名前

  NixOSのホストは`networking.hostName`をそのまま使う。
  ホストでない環境(home-managerだけで入れる環境など)は、
  その構成の側に名前を静的に書く。
  決め方は`holder-module.nix`に書いている。

  `holders.json`に載っていないholderと`null`は、鍵を1つも持っていないものとして扱う。
  鍵を持たない環境をいちいち書かずに済むように。

  # 失効と有効期限

  失効した鍵は持っていないものとして扱う。
  失効した鍵の秘密鍵が端末に残っていても、もう使えないから。
  失効は公開鍵の側の出来事なので、
  `holders.json`から消し忘れていても評価は止めない。

  同じフィンガープリントの鍵が複数の公開鍵のJSONに出てきたら評価を止める。
  古い書き出しと新しい書き出しの両方に同じ鍵があると、
  どちらを使うかによって失効していない古い状態が勝ち、
  失効させた認証の鍵が受け入れられ続けかねないから。

  有効期限は見ない。
  現在時刻と比べる必要があり、純粋な評価では現在時刻を読めないから。

  # `default.nix`から分けている理由

  `default.nix`は1つの証明書の識別子を並べたもので、多くのモジュールが読んでいる。
  holderの表は複数の証明書をまたぎ、それらと独立して変わるので、
  使う側だけが読み込めるように分けている。
*/
let
  capabilityNames = [
    "certify"
    "sign"
    "encrypt"
    "authenticate"
  ];

  hasSuffix =
    suffix: string:
    let
      stringLength = builtins.stringLength string;
      suffixLength = builtins.stringLength suffix;
    in
    stringLength >= suffixLength
    && builtins.substring (stringLength - suffixLength) suffixLength string == suffix;

  readJson = path: builtins.fromJSON (builtins.readFile path);

  /**
    証明書の一覧と`holders.json`の中身から、引くための関数を組み立てる。
    テストで架空の証明書を渡せるように、ファイルの読み込みと分けている。
  */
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

  publicKeyFiles = builtins.filter (name: hasSuffix "-public-key.json" name) (
    builtins.attrNames (builtins.readDir ./.)
  );

  holders = mkHolders {
    certificates = builtins.concatMap (name: (readJson (./. + "/${name}")).certificates) publicKeyFiles;
    inherit ((readJson ./holders.json)) holders;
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
assert builtins.all (name: tests.${name} || throw "holders.nixのテストが失敗しました: ${name}") (
  builtins.attrNames tests
);
holders
