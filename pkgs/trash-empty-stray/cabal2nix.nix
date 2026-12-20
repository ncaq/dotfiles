# cabal2nixが`trash-empty-stray.cabal`から生成する式。
# 手で書き換えずに`nix fmt`で生成し直す。
{
  mkDerivation,
  base,
  containers,
  filepath,
  himari,
  lib,
  optparse-applicative,
  os-string,
  path,
  sandwich,
  text,
  unix,
}:
mkDerivation {
  pname = "trash-empty-stray";
  version = "0.1.0.0";
  src = ./.;
  isLibrary = true;
  isExecutable = true;
  libraryHaskellDepends = [
    base
    containers
    filepath
    himari
    optparse-applicative
    os-string
    path
    unix
  ];
  executableHaskellDepends = [
    base
    himari
  ];
  testHaskellDepends = [
    base
    himari
    optparse-applicative
    os-string
    path
    sandwich
    text
    unix
  ];
  testToolDepends = [ sandwich ];
  description = "trash-emptyが見つけられないゴミ箱を探して掃除するコマンド";
  license = lib.meta.getLicenseFromSpdxId "GPL-2.0-or-later";
  mainProgram = "trash-empty-stray";
}
