# PostgreSQLのコンテナの中継のソケットへ、ホストのクライアントが繋がることを確認します。
#
# コンテナの中のクライアントのユーザが作ったソケットが、
# `pick`のユーザ名前空間とidmapを越えてホストから同じユーザの所有に見えないと、繋がりません。
# `postgresql-ready.service`は、ホストのユーザとして自分専用のソケットへ繋がった時だけ起動し終えます。
# 他のクライアントのソケットも、同じ定義から同じ渡し方で作られます。
#
# 中継の先の認証とデータベースと拡張は、`nixos/host/seminar/postgresql.test.nix`が見ています。
{ lib, config, ... }:
let
  # 構成をホストの外に持つコンテナでは、サービスではなく中の通常のユーザが、グループの権限で繋ぎます。
  # 渡し方が同じでも、中の構成のグループと`psql`の既定のロールが効いているかは別に決まるので、
  # 実際に繋いで確かめます。
  guests = lib.filterAttrs (_: c: c.flake != null && c.local.postgres) config.containers;
  membersOf =
    name: c:
    let
      members = lib.attrNames (
        lib.filterAttrs (_: user: lib.elem name user.extraGroups) c.local.guestConfig.users.users
      );
    in
    assert lib.assertMsg (members != [ ]) "${name}の中に、PostgreSQLのソケットへ繋がるグループのユーザが居ません";
    members;
in
if config.containers ? postgresql then { guest_members = lib.mapAttrs membersOf guests; } else null
