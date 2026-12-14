# cabal2nixが`gpg-earendel.cabal`から生成する式。
# 手で書き換えずに`nix fmt`で生成し直す。
{
  mkDerivation,
  base,
  bytestring,
  himari,
  lib,
  megaparsec,
  optparse-applicative,
  sandwich,
  text,
}:
mkDerivation {
  pname = "gpg-earendel";
  version = "0.1.0.0";
  src = ./.;
  isLibrary = true;
  isExecutable = true;
  libraryHaskellDepends = [
    base
    bytestring
    himari
    megaparsec
    optparse-applicative
    text
  ];
  executableHaskellDepends = [
    base
    himari
  ];
  testHaskellDepends = [
    base
    himari
    megaparsec
    optparse-applicative
    sandwich
    text
  ];
  testToolDepends = [ sandwich ];
  description = "GnuPGの鍵束の管理を助けるコマンド";
  license = lib.meta.getLicenseFromSpdxId "Apache-2.0";
  mainProgram = "gpg-earendel";
}
