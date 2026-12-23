# 構成をホストの外に持つコンテナ(`nixos/container/template.nix`)が、
# テストVMの中で実際に起動して使えることを確認します。
# 今はseminarのynspise(`nixos/host/seminar/ynspise.nix`)だけです。
#
# このコンテナは独立したホストの構成をそのまま起動するので、
# 他のコンテナと違って、ホストの構成を評価してもコンテナの中の振る舞いは確かめられません。
# ホスト自身のブートテストもVMとしてはブートできないので持っていません。
# 実際に`pick`のユーザ名前空間の中で起動して確かめます。
{
  lib,
  config,
  ...
}:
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

  # ディレクトリを覆うマウントは、パスの前方一致が最も長いものです。
  covers =
    mountPoint: path: mountPoint == "/" || path == mountPoint || lib.hasPrefix "${mountPoint}/" path;
  mountOptionsOf =
    path:
    let
      mountPoints = lib.filter (mountPoint: covers mountPoint path) (lib.attrNames config.fileSystems);
      longest = lib.foldl' (
        best: mountPoint: if lib.stringLength mountPoint > lib.stringLength best then mountPoint else best
      ) "" mountPoints;
    in
    config.fileSystems.${longest}.options or [ ];
  # 書き込める形でidmapで渡すディレクトリのうち、`nosuid`の付いたマウントの上に無いもの。
  # idmapで渡すと、中のrootが作ったファイルはホストではrootの所有になります。
  # このコンテナの中のrootには人やエージェントがsshで入って`sudo`でなれるので、
  # setuidのファイルを置かれてもホストで効かないように、置き場所を`nosuid`にしておきます。
  # 条件やオプションが書き換えられて`nosuid`が抜けても、評価もブートも通ったままになります。
  #
  # 他のコンテナの`local.persist`のディレクトリは見ません。
  # `nixos/container/template.nix`が`0750`でサービスユーザの所有にしていて、
  # ホストの権限の無いユーザは辿れないためです。
  withoutNosuid = lib.concatLists (
    lib.mapAttrsToList (
      name: c:
      map (mount: "${name}: ${mount.hostPath}") (
        lib.filter (mount: !mount.isReadOnly && !lib.elem "nosuid" (mountOptionsOf mount.hostPath)) (
          lib.attrValues c.local.idmapBindMounts
        )
      )
    ) guests
  );
in
assert lib.assertMsg (
  withoutNosuid == [ ]
) "中のrootが書き込めるディレクトリが、`nosuid`の付いたマウントの上にありません: ${lib.concatStringsSep ", " withoutNosuid}";
if guests == { } then
  null
else
  {
    users = lib.mapAttrs userOf guests;
  }
