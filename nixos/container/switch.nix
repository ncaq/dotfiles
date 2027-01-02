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
  inherit (config.systemd) services;
  nameOf = lib.removeSuffix ".service";

  # `requiredBy`で逆から宣言した依存の、必要とする側のユニットから、必要とされるサービスへの対応。
  requirementsFromReverse = lib.zipAttrs (
    lib.concatLists (
      lib.mapAttrsToList (name: service: map (unit: { ${unit} = name; }) service.requiredBy) services
    )
  );
  # 止まると`name`のサービスも一緒に止まるサービス。
  requirementsOf =
    name:
    let
      service = services.${name};
      units = service.requires ++ service.requisite ++ service.bindsTo ++ service.partOf;
    in
    lib.filter (requirement: services ? ${requirement}) (
      map nameOf (lib.filter (lib.hasSuffix ".service") units)
    )
    ++ requirementsFromReverse."${name}.service" or [ ];
  # `name`のサービス自身と、そこから依存を辿って届く全てのサービス。
  requirementClosure =
    name:
    map (item: item.key) (
      builtins.genericClosure {
        startSet = [ { key = name; } ];
        operator = item: map (key: { inherit key; }) (requirementsOf item.key);
      }
    );

  # 変更があると、切り替えの最初に止められるサービスか。
  isStoppedFirst =
    name:
    let
      service = services.${name};
      # 終わると停止した状態に戻るサービスは、切り替えの時には既に止まっている。
      isTransient =
        service.serviceConfig.Type or null == "oneshot"
        && !(service.serviceConfig.RemainAfterExit or false);
    in
    service.restartIfChanged && !service.reloadIfChanged && service.stopIfChanged && !isTransient;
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
        unit = "container@${name}";
        stoppedFirst = lib.filter isStoppedFirst (requirementClosure unit);
      in
      {
        # 切り替えで再起動しないコンテナには、短くする停止の時間が無いので見ない。
        assertion = services.${unit}.restartIfChanged -> stoppedFirst == [ ];
        message = "containers.${name}: 構成の切り替えの最初に止められて、コンテナも一緒に止めるサービスがあります: ${lib.concatStringsSep ", " stoppedFirst}。そのサービスの`stopIfChanged`を切ってください(`nixos/container/switch.nix`)";
      }
    ) config.containers;
  };
}
