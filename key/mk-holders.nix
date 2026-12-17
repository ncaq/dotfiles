/**
  証明書の一覧と`holders.json`の中身から、holderごとに持っている鍵とその能力を引く関数を組み立てる。

  型: { certificates, holders } -> { holderNames, keysOf, capabilitiesOf, signerFor }

  - `certificates`: 公開鍵のJSONの`certificates`を全て繋げたもの
  - `holders`: `holders.json`の`holders`
  - `holderNames`: `holders`に載っているholderの名前の一覧
  - `keysOf holder`: holderが持っている鍵の一覧。
    要素は公開鍵のJSONの`primaryKey`か`subkeys`の要素そのもの
  - `capabilitiesOf holder`: holderが持っている鍵の能力の論理和。
    `{ certify, sign, encrypt, authenticate }`の真偽値
  - `signerFor holder address`: holderがメールアドレス`address`として署名する時に使う鍵。
    `{ primaryKey, key }`で、`key`が署名する鍵、`primaryKey`がその証明書の主鍵。
    失効していないユーザIDに`address`を持つ証明書の鍵だけから、作成日時が最も新しいものを選ぶ。
    該当する鍵を持っていなければ`null`。
    どの証明書のユーザIDにも無いアドレスは書き間違いとして評価を止める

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

      # ユーザIDは`名前 <アドレス>`か、アドレスだけの形をしている。
      addressOf =
        userId:
        let
          matched = builtins.match ".*<([^<>]+)>" userId;
        in
        if matched == null then userId else builtins.head matched;

      hasAddress =
        address: certificate:
        builtins.any (userId: !userId.revoked && addressOf userId.userId == address) certificate.userIds;

      # 署名の能力だけで選ぶと、
      # 別のアドレスの証明書の鍵を持つ環境でその鍵を選んでしまうので、
      # アドレスを持つ証明書の鍵に絞る。
      signerFor =
        holder: address:
        let
          held = map (key: key.fingerprint) (keysOf holder);
          signersIn =
            certificate:
            map
              (key: {
                inherit (certificate) primaryKey;
                inherit key;
              })
              (
                builtins.filter (key: key.capabilities.sign && builtins.elem key.fingerprint held) (
                  [ certificate.primaryKey ] ++ certificate.subkeys
                )
              );
          signers = builtins.concatMap signersIn (builtins.filter (hasAddress address) certificates);
          # 鍵を持たない環境の`null`と、アドレスの書き間違いを見分ける。
          # アドレスの大文字小文字は正規化しない。
          # メールアドレスの型はNixに無く、ローカル部の大文字小文字は区別され得るので、
          # 手で正規化するより、どの証明書にも無いアドレスとして止める方が確実。
          # 失効したユーザIDのアドレスは書き間違いではないので、止めずに`null`にする。
          known = builtins.any (
            certificate: builtins.any (userId: addressOf userId.userId == address) certificate.userIds
          ) certificates;
        in
        assert known || throw "アドレス`${address}`をユーザIDに持つ証明書が公開鍵のJSONにありません";
        # 副鍵を更新する間は新旧の両方を持っていることがあり、新しい方で署名したいから。
        builtins.foldl' (
          newest: signer:
          if newest == null || signer.key.created.unix > newest.key.created.unix then signer else newest
        ) null signers;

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
        signerFor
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
      mkUserId = userId: revoked: { inherit userId revoked; };
      mkSigner =
        fingerprint: unix: mkKey fingerprint { sign = true; } false // { created = { inherit unix; }; };
      signers = mkHolders {
        certificates = [
          {
            primaryKey = mkKey "OWNER" { certify = true; } false;
            userIds = [
              (mkUserId "owner <owner@example.com>" false)
              (mkUserId "owner <old@example.com>" true)
            ];
            subkeys = [
              (mkSigner "OWNER-OLD" 1)
              (mkSigner "OWNER-NEW" 2)
              # 最も新しいが失効しているので選ばれない。
              (mkSigner "OWNER-REVOKED" 5 // { revoked = true; })
            ];
          }
          {
            primaryKey = mkSigner "AGENT" 3;
            userIds = [ (mkUserId "agent@example.com" false) ];
            subkeys = [ ];
          }
          {
            primaryKey = mkSigner "SHARED" 4;
            userIds = [ (mkUserId "agent <owner@example.com>" false) ];
            subkeys = [ ];
          }
        ];
        holders = {
          owner.keys = [
            "OWNER-OLD"
            "OWNER-NEW"
            "OWNER-REVOKED"
          ];
          agent.keys = [ "AGENT" ];
          shared.keys = [ "SHARED" ];
        };
      };
      signerFingerprints =
        holder: address:
        let
          signer = signers.signerFor holder address;
        in
        if signer == null then
          null
        else
          [
            signer.primaryKey.fingerprint
            signer.key.fingerprint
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
      # アドレスに紐付く証明書の鍵のうち、失効していない最も新しいもので署名する。
      signerNewest =
        signerFingerprints "owner" "owner@example.com" == [
          "OWNER"
          "OWNER-NEW"
        ];
      # 署名の能力があっても、別のアドレスの証明書の鍵なら使わない。
      signerOtherAddress = signerFingerprints "agent" "owner@example.com" == null;
      # 名前の無いユーザIDも読む。
      signerBareAddress =
        signerFingerprints "agent" "agent@example.com" == [
          "AGENT"
          "AGENT"
        ];
      # 同じアドレスの証明書が複数あっても、持っている方の主鍵と鍵を返す。
      signerSharedAddress =
        signerFingerprints "shared" "owner@example.com" == [
          "SHARED"
          "SHARED"
        ];
      # 失効したユーザIDのアドレスでは署名しない。
      signerRevokedUserId = signerFingerprints "owner" "old@example.com" == null;
      # 鍵を持たない環境では署名しない。
      signerNullHolder = signerFingerprints null "owner@example.com" == null;
      # どの証明書にも無いアドレスは書き間違いとして評価を止める。
      # 大文字小文字だけが違うアドレスも、黙って署名しなくなるのではなく止める。
      signerUnknownAddress =
        !(builtins.tryEval (signers.signerFor null "nobody@example.com")).success
        && !(builtins.tryEval (signers.signerFor "owner" "Owner@example.com")).success;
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
