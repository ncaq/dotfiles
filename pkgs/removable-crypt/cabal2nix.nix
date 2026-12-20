# cabal2nixが`removable-crypt.cabal`から生成する式。
# 手で書き換えずに`nix fmt`で生成し直す。
{
  mkDerivation,
  base,
  himari,
  lib,
  optparse-applicative,
  sandwich,
  text,
  unix,
}:
mkDerivation {
  pname = "removable-crypt";
  version = "0.1.0.0";
  src = ./.;
  isLibrary = true;
  isExecutable = true;
  libraryHaskellDepends = [
    base
    himari
    optparse-applicative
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
    sandwich
  ];
  testToolDepends = [ sandwich ];
  description = "暗号化されたリムーバブルデバイスをマウントしてアンマウントし、バックアップするコマンド";
  license = lib.meta.getLicenseFromSpdxId "GPL-2.0-or-later";
  mainProgram = "removable-crypt";
}
