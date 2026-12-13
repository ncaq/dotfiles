# cabal2nixが`dotfiles-check.cabal`から生成する式。
# 手で書き換えずに`nix fmt`で生成し直す。
{
  mkDerivation,
  base,
  bytestring,
  containers,
  himari,
  http-conduit,
  lib,
  megaparsec,
  optparse-applicative,
  sandwich,
  text,
}:
mkDerivation {
  pname = "dotfiles-check";
  version = "0.1.0.0";
  src = ./.;
  isLibrary = true;
  isExecutable = true;
  libraryHaskellDepends = [
    base
    bytestring
    containers
    himari
    http-conduit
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
    optparse-applicative
    sandwich
  ];
  testToolDepends = [ sandwich ];
  description = "dotfilesの統合チェックを今のマシンに合った設定のnix-fast-buildで実行する";
  license = lib.meta.getLicenseFromSpdxId "Apache-2.0";
  mainProgram = "dotfiles-check";
}
