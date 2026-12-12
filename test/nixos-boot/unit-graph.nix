/**
  実機の構成のユニットの文面から、ユニット同士の依存関係を読み取る道具。

  型: { lib, config } -> AttrSet

  テストVMで起動できないユニットを、
  起動できない原因になるユニットから逆向きに辿って集めるために使う。
  `secret-dependents.nix`と`tailscale-dependents.nix`が、辿る起点と辿る依存の種類を変えて使う。
*/
{ lib, config }:
let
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

  # `units`のどれかを起動するsocket。
  # 起動する相手が無効化されていると、systemdはsocketの起動を拒んで失敗にする。
  socketsTriggering =
    units:
    lib.filter (
      name: isSocket name && lib.any (unit: lib.elem unit units) (triggeredBy name)
    ) unitNames;

  /**
    `roots`が起動できない時に、連れて起動できなくなるユニットを全て集める。
    結果は`roots`を含む。

    `keys`は、依存する相手を書く文面の項目。
    `Requires=`のように`=`まで含めて書く。
    `requiredBy`で逆から宣言したものは、`Requires=`と同じに扱って常に辿る。
    起動するtimerとpathも常に辿る。

    `follows`は、辿った先のユニットを結果に入れるかを決める。
    入れなかったユニットからは、その先へ辿らない。
  */
  dependentsClosure =
    {
      roots,
      keys,
      follows ? (_: true),
    }:
    let
      # 起動できなくなるユニットから、それに連れて起動できなくなるユニットへの対応。
      # 依存される相手から依存するユニットへの対応と、
      # 起動されるユニットから起動するtimerとpathへの対応を合わせる。
      dependentsOf = lib.zipAttrsWith (_: lib.concatLists) (
        lib.concatLists (
          lib.mapAttrsToList (
            name: unit:
            map (requirement: { ${requirement} = [ name ]; }) (
              valuesOf keys name ++ lib.optionals (isTimerOrPath name) (triggeredBy name)
            )
            ++ [ { ${name} = unit.requiredBy; } ]
          ) config.systemd.units
        )
      );
    in
    map (item: item.key) (
      builtins.genericClosure {
        startSet = map (key: { inherit key; }) roots;
        operator = item: map (key: { inherit key; }) (lib.filter follows (dependentsOf.${item.key} or [ ]));
      }
    );
in
{
  inherit
    textOf
    isTimerOrPath
    socketsTriggering
    dependentsClosure
    ;
}
