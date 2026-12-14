# cabal2nixが`gpg-earendel.cabal`から生成する式。
# 手で書き換えずに`nix fmt`で生成し直す。
{
  mkDerivation,
  base,
  himari,
  lib,
  optparse-applicative,
  sandwich,
}:
mkDerivation {
  pname = "gpg-earendel";
  version = "0.1.0.0";
  src = ./.;
  isLibrary = true;
  isExecutable = true;
  libraryHaskellDepends = [
    base
    himari
    optparse-applicative
  ];
  executableHaskellDepends = [
    base
    himari
  ];
  testHaskellDepends = [
    base
    himari
    optparse-applicative
    sandwich
  ];
  testToolDepends = [ sandwich ];
  description = "GnuPGの鍵束の管理を助けるコマンド";
  license = lib.meta.getLicenseFromSpdxId "Apache-2.0";
  mainProgram = "gpg-earendel";
}
