# 暗号化されたリムーバブルデバイスをマウントしてアンマウントし、バックアップするコマンド。
#
# `mount`と`unmount`と`backup`のサブコマンドを持つ。
# 隣の`module.nix`がデバイスごとに引数を付けて、`mnt-<名前>`と`umnt-<名前>`と`backup-<名前>`として包む。
{
  lib,
  haskell,
  localHaskellPackages,
  makeWrapper,
  btrfs-progs,
  snapper,
  systemd,
  util-linux,
}:
let
  source = lib.fileset.toSource {
    root = ./.;
    fileset = lib.fileset.unions [
      ./removable-crypt.cabal
      ./app
      ./src
      ./test
    ];
  };
  package = haskell.lib.compose.overrideCabal { src = source; } (
    localHaskellPackages.callPackage ./cabal2nix.nix { }
  );
in
lib.pipe package [
  (haskell.lib.compose.overrideCabal (old: {
    buildTools = (old.buildTools or [ ]) ++ [ makeWrapper ];
    # 復号とマウントとスナップショットとその転送は外部コマンドに任せるので、PATHへ足して包む。
    # snbkはsnapperに、mountpointはutil-linuxに入っている。
    postInstall = (old.postInstall or "") + ''
      wrapProgram "$out/bin/removable-crypt" \
        --prefix PATH : ${
          lib.makeBinPath [
            btrfs-progs
            snapper
            systemd
            util-linux
          ]
        }
    '';
  }))
  haskell.lib.compose.justStaticExecutables
]
