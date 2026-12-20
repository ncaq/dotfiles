# cabal2nixが`garage-setup.cabal`から生成する式。
# 手で書き換えずに`nix fmt`で生成し直す。
{
  mkDerivation,
  base,
  bytestring,
  himari,
  http-conduit,
  http-types,
  lib,
  sandwich,
  text,
  unix,
  wai,
  warp,
}:
mkDerivation {
  pname = "garage-setup";
  version = "0.1.0.0";
  src = ./.;
  isLibrary = true;
  isExecutable = true;
  libraryHaskellDepends = [
    base
    bytestring
    himari
    http-conduit
    text
    unix
  ];
  executableHaskellDepends = [
    base
    himari
  ];
  testHaskellDepends = [
    base
    himari
    http-types
    sandwich
    text
    unix
    wai
    warp
  ];
  testToolDepends = [ sandwich ];
  description = "GarageのS3バケットとキーを用意するコマンド";
  license = lib.meta.getLicenseFromSpdxId "AGPL-3.0-or-later";
  mainProgram = "garage-setup";
}
