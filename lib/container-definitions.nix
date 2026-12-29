/**
  実機の構成から、コンテナの中の構成をモジュールのリストとして取り出す関数。

  型: NixosSystem -> String -> [Module]

  取り出したものを別のマシンの`imports`に渡すと、
  実機のコンテナの中と同じ構成を、コンテナの外枠やホスト無しで組み立てられる。
  NixOS Testのマシンはsystemd-nspawnのコンテナなので、
  ホストをブートせずに実機のコンテナの中身を動かして確かめるのに使う。

  `containers.<name>.config`の値は評価が済んだ後の構成で、別のマシンへは読み込ませられない。
  なので定義の方を取り出す。
  定義を1つずつ書き写すと、モジュールを足した時に写し忘れても気付けない。

  ホストがbind mountで渡すディレクトリは、空のディレクトリとして中に作る。
  所有者とモードは、ホストのtmpfilesがそのディレクトリを作るルールから引く。
  ホストのtmpfilesが作らないものは、rootの所有の`0755`にする。
*/
{ lib }:
nixosSystem: name:
let
  inherit (nixosSystem) config options;
  container = config.containers.${name};
  # `[ <種類> <パス> <モード> <ユーザ> <グループ> ... ]`の形。
  hostRules = map (
    rule: lib.filter (field: field != "") (lib.splitString " " rule)
  ) config.systemd.tmpfiles.rules;
  directoryRule =
    guestPath: mount:
    let
      hostRule = lib.findFirst (fields: lib.elemAt fields 1 == mount.hostPath) null hostRules;
      ownership = if hostRule == null then "0755 root root" else toString (lib.sublist 2 3 hostRule);
    in
    "d ${guestPath} ${ownership} -";
in
options.containers.valueMeta.attrs.${name}.configuration.options.config.definitions
++ [
  {
    systemd.tmpfiles.rules = lib.mapAttrsToList directoryRule (
      container.bindMounts // container.local.idmapBindMounts
    );
  }
]
