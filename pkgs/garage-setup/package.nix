# GarageのS3バケットとキーを用意するコマンド。
#
# `nixos/host/seminar/garage-bucket.nix`が作るサービスから呼ばれる。
# 何をするかは`src/GarageSetup/Setup.hs`に、
# 入力の環境変数は`src/GarageSetup/Config.hs`に書いてある。
#
# Admin APIは自前でHTTPを叩くので、外部コマンドへの依存は無い。
{
  lib,
  haskell,
  localHaskellPackages,
}:
let
  # 動かすものだけをstoreへ入れる。
  # ディレクトリをそのまま渡すと`dist-newstyle`のような作業中のファイルまで付いてくる。
  source = lib.fileset.toSource {
    root = ./.;
    fileset = lib.fileset.unions [
      ./garage-setup.cabal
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
  # seminarのクロージャへGHCを持ち込まない。
  haskell.lib.compose.justStaticExecutables
]
