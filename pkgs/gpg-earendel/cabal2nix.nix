# cabal2nixが`gpg-earendel.cabal`から生成する式。
# 手で書き換えずに`nix fmt`で生成し直す。
{
  mkDerivation,
  aeson-pretty,
  base,
  bytestring,
  containers,
  filelock,
  himari,
  lib,
  megaparsec,
  optparse-applicative,
  sandwich,
  text,
  typed-process,
}:
mkDerivation {
  pname = "gpg-earendel";
  version = "0.1.0.0";
  src = ./.;
  isLibrary = true;
  isExecutable = true;
  libraryHaskellDepends = [
    aeson-pretty
    base
    bytestring
    containers
    filelock
    himari
    megaparsec
    optparse-applicative
    text
    typed-process
  ];
  executableHaskellDepends = [
    base
    himari
  ];
  testHaskellDepends = [
    base
    bytestring
    containers
    himari
    megaparsec
    optparse-applicative
    sandwich
    text
    typed-process
  ];
  testToolDepends = [ sandwich ];
  description = "GnuPGの鍵束の管理を助けるコマンド";
  license = lib.meta.getLicenseFromSpdxId "Apache-2.0";
  mainProgram = "gpg-earendel";
}
