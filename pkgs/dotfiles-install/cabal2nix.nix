# cabal2nixが`dotfiles-install.cabal`から生成する式。
# 手で書き換えずに`nix fmt`で生成し直す。
{
  mkDerivation,
  base,
  himari,
  lib,
  optparse-applicative,
  sandwich,
  text,
  typed-process,
  unix,
}:
mkDerivation {
  pname = "dotfiles-install";
  version = "0.1.0.0";
  src = ./.;
  isLibrary = true;
  isExecutable = true;
  libraryHaskellDepends = [
    base
    himari
    optparse-applicative
    text
    typed-process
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
    text
  ];
  testToolDepends = [ sandwich ];
  description = "dotfilesの設定を今の環境に合ったコマンドで適用する";
  license = lib.meta.getLicenseFromSpdxId "Apache-2.0";
  mainProgram = "dotfiles-install";
}
