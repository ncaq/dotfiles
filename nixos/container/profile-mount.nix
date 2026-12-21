/**
  コンテナのプロファイルとGCのルートのディレクトリを、
  setuidも実行もデバイスファイルも効かないマウントにする。

  nixpkgsのコンテナのモジュールは、コンテナごとに以下の2つを、
  コンテナの中の`/nix/var/nix/profiles`と`/nix/var/nix/gcroots`として読み書きできる形で渡す。

  - `/nix/var/nix/profiles/per-container/<名前>`
  - `/nix/var/nix/gcroots/per-container/<名前>`

  ユーザ名前空間を持つコンテナにはidmapで渡すので、
  中のrootが作ったファイルはホストではrootの所有になる。
  どちらも`nosuid`の無い`/`の上にあって、ホストの誰でも辿れる。
  コンテナのrootを奪われると、setuidを付けた実行ファイルを置かれて、
  ホストの権限の無いユーザが実行するだけでホストのrootになれてしまう。

  2つの親のディレクトリへ自分自身へのbind mountを重ねて、`restrictMountOptions`を付ける。
  `nixos/host/seminar/samba.nix`の状態のディレクトリと同じやり方。
  コンテナへのbindはこのマウントを複製するので、コンテナの中でも同じフラグになる。

  置かれるのはストアへのリンクだけなので、`noexec`も付けられる。
  リンクを辿った先の実行ファイルは、リンクのあるマウントではなく、
  実体のあるストアのマウントのフラグで判定される。
  プロファイルから起動する`init`も、中の`/run/current-system`の先も、そのまま実行できる。

  マウントポイントが無ければsystemdが作るので、bindの元も同時に揃う。
*/
{
  lib,
  config,
  restrictMountOptions,
  ...
}:
let
  directories = [
    "/nix/var/nix/profiles/per-container"
    "/nix/var/nix/gcroots/per-container"
  ];
in
{
  fileSystems = lib.mkIf (config.containers != { }) (
    lib.genAttrs directories (directory: {
      device = directory;
      fsType = "none";
      options = [ "bind" ] ++ restrictMountOptions;
    })
  );
}
