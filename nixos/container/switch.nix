/**
  構成の切り替えで、コンテナが止まっている時間を短くする。

  switch-to-configurationは、変更のあったサービスを既定では最初に全て止めて、
  構成の有効化と、他のユニットの再起動を終えてから、最後にまとめて起動する。
  nixpkgsの更新のように多くのユニットが変わる時は、
  数秒で起動し直せるコンテナも、最も遅いユニットの停止や再起動が終わるまで止まったままになる。
  `stopIfChanged`を切ったサービスは、有効化が終わってから再起動されるので、
  止まっているのは、自分と依存する相手が停止して起動する間だけになる。

  # コンテナが必要とするサービス

  `requires`や`bindsTo`で必要とする相手が止まると、コンテナも一緒に止まる。
  相手が既定のまま最初に止められると、コンテナの側だけで切っていても、コンテナも最初に止まる。
  コンテナが必要とするサービスでは、そのサービスの定義でも`stopIfChanged`を切る。
  切り忘れても、評価もブートも通って止まる時間が延びるだけなので、下の`assertions`で確かめる。

  `after`で順序だけを付けた相手は、止まってもコンテナを止めないので、`assertions`では見ない。
  ただし既定のままだと、起動するのはコンテナの再起動が終わった後になる。
  コンテナより先に新しい定義で動かす必要があるなら、そのサービスでも切る。
*/
{ lib, config, ... }:
let
  inherit (config.systemd) services sockets;

  # ユニットの名前から定義への対応。
  # 切り替えの最初に止められるのは、サービスと、サービスに対応するソケットだけ。
  units =
    lib.mapAttrs' (name: lib.nameValuePair "${name}.service") services
    // lib.mapAttrs' (name: lib.nameValuePair "${name}.socket") sockets;

  # 依存に書かれた`unit`が使う定義の名前。構成で定義していないユニットでは空になる。
  # テンプレートのインスタンスのサービスは、専用の定義が無ければテンプレートの定義で動く。
  definitionNamesOf =
    unit:
    let
      instance = builtins.match "(.+@).+\\.service" unit;
      template = "${lib.head instance}.service";
    in
    if units ? ${unit} then
      [ unit ]
    else
      lib.optional (instance != null && units ? ${template}) template;

  # `requiredBy`で逆から宣言した依存の、必要とする側のユニットから、必要とされるユニットへの対応。
  requirementsFromReverse = lib.zipAttrs (
    lib.concatLists (
      lib.mapAttrsToList (
        unit: definition: map (dependent: { ${dependent} = unit; }) definition.requiredBy
      ) units
    )
  );
  # 止まると`unit`も一緒に止まるユニット。
  requirementsOf =
    unit:
    let
      definition = units.${unit};
    in
    lib.concatMap definitionNamesOf (
      definition.requires ++ definition.requisite ++ definition.bindsTo ++ definition.partOf
    )
    ++ requirementsFromReverse.${unit} or [ ];
  # `unit`自身と、そこから依存を辿って届く全てのユニット。
  requirementClosure =
    unit:
    map (item: item.key) (
      builtins.genericClosure {
        startSet = [ { key = unit; } ];
        operator = item: map (key: { inherit key; }) (requirementsOf item.key);
      }
    );

  # 変更があると、切り替えの最初に止められるサービスか。
  isServiceStoppedFirst =
    service:
    let
      # 終わると停止した状態に戻るサービスは、切り替えの時には既に止まっている。
      isTransient =
        service.serviceConfig.Type or null == "oneshot"
        && !(service.serviceConfig.RemainAfterExit or false);
    in
    service.restartIfChanged && !service.reloadIfChanged && service.stopIfChanged && !isTransient;
  # ソケットは、同じ名前のサービスが最初に止められる時に、一緒に止められる。
  # テンプレートのインスタンスのソケットは対象にならない。
  # switch-to-configurationは、インスタンスの名前を除いた`foo.socket`しか探さない。
  isStoppedFirst =
    unit:
    let
      name = lib.removeSuffix ".socket" (lib.removeSuffix ".service" unit);
    in
    services ? ${name} && isServiceStoppedFirst services.${name};
in
{
  config = lib.mkIf (config.containers != { }) {
    systemd.services = {
      # 既定では、変更があると`systemd-machined.socket`も一緒に止められて、最後に起動される。
      # 先に再起動するコンテナがD-Bus経由でmachinedを起動すると、
      # その後のソケットの起動が、サービスが既に動いていることを理由に拒まれて、切り替えが失敗で終わる。
      # 切っておくと、ソケットは止められずにサービスだけが再起動される。
      # 動いているコンテナの登録は`/run`に残っていて、再起動したmachinedが読み直す。
      systemd-machined.stopIfChanged = false;
    }
    // lib.mapAttrs' (
      name: _: lib.nameValuePair "container@${name}" { stopIfChanged = false; }
    ) config.containers;

    assertions = lib.mapAttrsToList (
      name: _:
      let
        stoppedFirst = lib.filter isStoppedFirst (requirementClosure "container@${name}.service");
      in
      {
        # 切り替えで再起動しないコンテナには、短くする停止の時間が無いので見ない。
        assertion = services."container@${name}".restartIfChanged -> stoppedFirst == [ ];
        message = "containers.${name}: 構成の切り替えの最初に止められて、コンテナも一緒に止めるユニットがあります: ${lib.concatStringsSep ", " stoppedFirst}。そのサービスか、ソケットに対応するサービスの`stopIfChanged`を切ってください(`nixos/container/switch.nix`)";
      }
    ) config.containers;
  };
}
