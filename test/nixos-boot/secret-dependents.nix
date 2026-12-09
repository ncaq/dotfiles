/**
  秘密情報が無いと起動できないユニットの名前を、実機の構成から集める。

  型: { lib, config } -> { disabled :: [ String ], unstartable :: [ String ] }

  テストVMには秘密鍵を渡さないので、sops-nixの秘密情報は1つも展開されない。
  それを必要とするユニットは、テストVMでは何を確かめることもなく失敗するだけになる。

  # `disabled`

  テストVMで無効化するユニット。以下を集める。

  - 秘密情報を読むユニット
    - `sops-install-secrets.service`。秘密情報を展開するユニットそのもの
    - 文面に秘密情報のパスが現れるユニット。
      `EnvironmentFile=`や`LoadCredential=`や、コマンドの引数や環境変数に書いたパスが当たる
    - 設定ファイルに秘密情報のパスが現れるコンテナの`container@<名前>.service`。
      コンテナへ渡す`--load-credential`やbind mountは、
      ユニットではなく`/etc/nixos-containers/<名前>.conf`に書かれる
  - 秘密情報を読むユニットを起動するsocket。
    起動する相手が無効化されていると、systemdはsocketの起動を拒んで失敗にする
  - `unstartable`のユニットを起動するtimerとpath

  パスの直前に`-`が付いているものは数えない。
  systemdの`EnvironmentFile=-<パス>`のように、ファイルが無くても構わないという指定だからである。

  # `unstartable`

  テストVMで起動できないユニット。
  `disabled`から、以下を逆向きに辿って全て集めたもの。

  - `Requires=`か`BindsTo=`で必要とするユニット。
    `requiredBy`で逆から宣言したものも同じに扱う。
    `Wants=`は相手が無くても起動するので辿らない
  - 起動するtimerとpath

  `disabled`の他は無効化しない。
  無効化されたユニットを必要とするユニットは、
  systemdがブートの時に起動の対象から外すので、失敗にならずに止まったままになる。

  timerとpathを無効化するのは、ブートの後に発火するからである。
  起動できないユニットを起動しようとして、その時に失敗する。

  socketは、起動する相手が`unstartable`なだけなら残す。
  繋がれるまでは相手を起動せず、待ち受けているかどうかは確かめられる。
  相手を無効化するとsocketも起動できなくなるので、`disabled`の他を無効化しない理由でもある。

  # ここで見付けられないもの

  ユニットの文面に現れない形で秘密情報を読むものは見付けられない。
  ユニットが読む設定ファイルの中にだけパスが書いてあるものがそうである。
  そういうユニットは、モジュールの側で`sops-install-secrets.service`を`requires`に宣言すれば、
  起動の対象から外れる。
  宣言は実機でも、秘密情報の展開に失敗した時にユニットを起動させない意味を持つ。
*/
{ lib, config }:
let
  secretPaths = map (secret: secret.path) (
    lib.attrValues config.sops.secrets ++ lib.attrValues config.sops.templates
  );
  blanks = map (_: "") secretPaths;
  # 秘密情報のパスを、無くても構わないという指定を除いて含むか。
  readsSecret =
    text:
    let
      withoutOptional = lib.replaceStrings (map (path: "-${path}") secretPaths) blanks text;
    in
    lib.replaceStrings secretPaths blanks withoutOptional != withoutOptional;

  textOf = unit: if unit.text == null then "" else builtins.unsafeDiscardStringContext unit.text;
  unitLines = lib.mapAttrs (_: unit: lib.splitString "\n" (textOf unit)) config.systemd.units;
  # ユニットの文面から、`keys`のどれかで始まる行の値を全て取り出す。
  # 値は空白で区切ったユニットの名前の並び。
  valuesOf =
    keys: name:
    lib.concatMap (
      line:
      lib.concatMap (
        key: lib.optionals (lib.hasPrefix key line) (lib.splitString " " (lib.removePrefix key line))
      ) keys
    ) unitLines.${name};

  secretUnits = lib.attrNames (
    lib.filterAttrs (_: unit: readsSecret (textOf unit)) config.systemd.units
  );
  secretContainers = lib.filter (
    name: readsSecret (textOf config.environment.etc."nixos-containers/${name}.conf")
  ) (lib.attrNames config.containers);
  consumers = lib.unique (
    [ "sops-install-secrets.service" ]
    ++ secretUnits
    ++ map (name: "container@${name}.service") secretContainers
  );

  # timerとsocketとpathが起動するユニット。
  # 相手を書いていなければ、同じ名前のserviceになる。
  triggeredBy =
    name:
    let
      match = builtins.match "(.*)\\.(timer|socket|path)" name;
      explicit = valuesOf [
        "Unit="
        "Service="
      ] name;
    in
    if match == null then
      [ ]
    else if explicit != [ ] then
      explicit
    else
      [ "${lib.head match}.service" ];
  isSocket = lib.hasSuffix ".socket";
  isTimerOrPath = name: lib.hasSuffix ".timer" name || lib.hasSuffix ".path" name;
  unitNames = lib.attrNames config.systemd.units;

  consumerSockets = lib.filter (
    name: isSocket name && lib.any (unit: lib.elem unit consumers) (triggeredBy name)
  ) unitNames;

  # 起動できなくなるユニットから、それに連れて起動できなくなるユニットへの対応。
  # 必要とされるユニットから必要とするユニットへの対応と、
  # 起動されるユニットから起動するtimerとpathへの対応を合わせる。
  dependentsOf = lib.zipAttrsWith (_: lib.concatLists) (
    lib.concatLists (
      lib.mapAttrsToList (
        name: unit:
        map (requirement: { ${requirement} = [ name ]; }) (
          valuesOf [
            "Requires="
            "BindsTo="
          ] name
          ++ lib.optionals (isTimerOrPath name) (triggeredBy name)
        )
        ++ [ { ${name} = unit.requiredBy; } ]
      ) config.systemd.units
    )
  );
  unstartable = map (item: item.key) (
    builtins.genericClosure {
      startSet = map (key: { inherit key; }) (consumers ++ consumerSockets);
      operator = item: map (key: { inherit key; }) (dependentsOf.${item.key} or [ ]);
    }
  );
  disabled = lib.unique (consumers ++ consumerSockets ++ lib.filter isTimerOrPath unstartable);
in
{
  disabled = lib.naturalSort disabled;
  unstartable = lib.naturalSort unstartable;
}
