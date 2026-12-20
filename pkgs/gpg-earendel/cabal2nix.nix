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
  http-conduit,
  http-types,
  lib,
  megaparsec,
  optparse-applicative,
  sandwich,
  text,
  typed-process,
  wai,
  warp,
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
    http-conduit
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
    http-types
    megaparsec
    optparse-applicative
    sandwich
    text
    typed-process
    wai
    warp
  ];
  testToolDepends = [ sandwich ];
  description = "GnuPGの鍵束の管理を助けるコマンド";
  license = lib.meta.getLicenseFromSpdxId "GPL-3.0-or-later";
  mainProgram = "gpg-earendel";
}
