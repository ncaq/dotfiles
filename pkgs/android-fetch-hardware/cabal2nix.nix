# cabal2nixが`android-fetch-hardware.cabal`から生成する式。
# 手で書き換えずに`nix fmt`で生成し直す。
{
  mkDerivation,
  base,
  himari,
  lib,
  megaparsec,
  sandwich,
  text,
}:
mkDerivation {
  pname = "android-fetch-hardware";
  version = "0.1.0.0";
  src = ./.;
  isLibrary = true;
  isExecutable = true;
  libraryHaskellDepends = [
    base
    himari
    megaparsec
    text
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
  description = "adbで繋いだAndroid端末のハードウェア情報をMarkdownのリストとして出す";
  license = lib.meta.getLicenseFromSpdxId "Apache-2.0";
  mainProgram = "android-fetch-hardware";
}
