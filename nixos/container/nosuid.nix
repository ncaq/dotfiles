/**
  コンテナの中のrootが書き込めるホストのディレクトリが、
  `nosuid`の付いたマウントの上にあることを確かめる。

  idmapで渡すディレクトリでは、中のrootが作ったファイルはホストではrootの所有になる。
  setuidを付けた実行ファイルを置かれると、
  ホストの権限の無いユーザが実行するだけでホストのrootになれてしまう。
  マウントの条件やオプションが書き換えられて`nosuid`が抜けても、
  評価もブートも通ったまま、コンテナの中の動きも変わらないので、ここで止める。

  `nosuid`を付けるのは、渡すディレクトリを決めている側になる。
  全てのコンテナに渡るものは`profile-mount.nix`が付けている。

  # 見るもの

  - nixpkgsのコンテナのモジュールが全てのコンテナへ渡す、プロファイルとGCのルートのディレクトリ
  - 構成をホストの外に持つコンテナ(`template.nix`)へ、`local.idmapBindMounts`で書き込める形で渡すディレクトリ。
    中のrootには人やエージェントがsshで入って`sudo`でなれる

  他のコンテナの`local.persist`のディレクトリは見ない。
  `template.nix`が`0750`でサービスユーザの所有にしていて、
  ホストの権限の無いユーザは辿れないため。
*/
{ lib, config, ... }:
let
  # ディレクトリを覆うマウントは、パスの前方一致が最も長いもの。
  covers =
    path: mountPoint: mountPoint == "/" || path == mountPoint || lib.hasPrefix "${mountPoint}/" path;
  mountOptionsOf =
    path:
    let
      longest = lib.foldl' (
        best: mountPoint: if lib.stringLength mountPoint > lib.stringLength best then mountPoint else best
      ) "" (lib.filter (covers path) (lib.attrNames config.fileSystems));
    in
    config.fileSystems.${longest}.options or [ ];

  guests = lib.filterAttrs (_: c: c.flake != null) config.containers;
  writableDirectories = [
    "/nix/var/nix/profiles/per-container"
    "/nix/var/nix/gcroots/per-container"
  ]
  ++ lib.concatMap (
    c:
    map (mount: mount.hostPath) (
      lib.filter (mount: !mount.isReadOnly) (lib.attrValues c.local.idmapBindMounts)
    )
  ) (lib.attrValues guests);
  withoutNosuid = lib.filter (path: !lib.elem "nosuid" (mountOptionsOf path)) writableDirectories;
in
{
  assertions = lib.mkIf (config.containers != { }) [
    {
      assertion = withoutNosuid == [ ];
      message = "コンテナの中のrootが書き込めるディレクトリが、`nosuid`の付いたマウントの上にありません: ${lib.concatStringsSep ", " withoutNosuid}";
    }
  ];
}
