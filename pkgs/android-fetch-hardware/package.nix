# adbで繋いだAndroid端末のハードウェア情報を、
# `plugins/ncaq-profile/skills/hardware/SKILL.md`へそのまま貼れるMarkdownのリストとして出すコマンド。
#
# `home/core/hardware.nix`でPATHへ入れていて、端末を繋いで引数無しで実行する。
# 何をどこから読むかは`src/AndroidFetchHardware/Describe.hs`に書いてある。
{
  lib,
  haskell,
  localHaskellPackages,
  makeWrapper,
  android-tools,
}:
let
  # 動かすものだけをstoreへ入れる。
  # ディレクトリをそのまま渡すと`dist-newstyle`のような作業中のファイルまで付いてくる。
  source = lib.fileset.toSource {
    root = ./.;
    fileset = lib.fileset.unions [
      ./android-fetch-hardware.cabal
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
    # 端末との通信は`adb`に任せるので、PATHへ足して包む。
    postInstall = (old.postInstall or "") + ''
      wrapProgram "$out/bin/android-fetch-hardware" \
        --prefix PATH : ${lib.makeBinPath [ android-tools ]}
    '';
  }))
  haskell.lib.compose.justStaticExecutables
]
