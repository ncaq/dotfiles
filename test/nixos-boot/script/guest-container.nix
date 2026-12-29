# 構成をホストの外に持つコンテナ(`nixos/container/template.nix`)が、
# テストVMの中で実際に起動して使えることを確認します。
# 今はseminarのynspise(`nixos/host/seminar/ynspise.nix`)だけです。
#
# このコンテナは独立したホストの構成をそのまま起動するので、
# 他のコンテナと違って、ホストの構成を評価してもコンテナの中の振る舞いは確かめられません。
# ホスト自身のブートテストもVMとしてはブートできないので持っていません。
# 実際に`pick`のユーザ名前空間の中で起動して確かめます。
{ lib, config, ... }:
let
  guests = lib.filterAttrs (_: c: c.flake != null) config.containers;
  # 中のユーザは、ホストの構成ではなく、コンテナが渡した中の構成(`local.guestConfig`)から引きます。
  # ホストと中でユーザの名前が同じだという前提を置かないためです。
  # `sudo`でrootになれることを見るので、`wheel`に入っている通常のユーザを選びます。
  userOf =
    name: c:
    let
      inherit (c.local.guestConfig.users) users;
      candidates = lib.filter (
        user: users.${user}.isNormalUser && lib.elem "wheel" users.${user}.extraGroups
      ) (lib.attrNames users);
    in
    assert lib.assertMsg (
      lib.length candidates == 1
    ) "${name}の中の`wheel`の通常のユーザが1人に決まりません: ${lib.concatStringsSep ", " candidates}";
    lib.head candidates;
in
if guests == { } then null else { users = lib.mapAttrs userOf guests; }
