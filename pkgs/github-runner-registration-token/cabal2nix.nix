# cabal2nixが`github-runner-registration-token.cabal`から生成する式。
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
  pname = "github-runner-registration-token";
  version = "0.1.0.0";
  src = ./.;
  isLibrary = true;
  isExecutable = true;
  libraryHaskellDepends = [
    base
    bytestring
    himari
    http-conduit
    http-types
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
  description = "GitHub Actionsのランナの登録トークンを発行してファイルに置くコマンド";
  license = lib.meta.getLicenseFromSpdxId "Apache-2.0";
  mainProgram = "github-runner-registration-token";
}
