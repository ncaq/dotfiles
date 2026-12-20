# cabal2nixが`wifi-wired-exclusive.cabal`から生成する式。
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
  pname = "wifi-wired-exclusive";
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
    text
  ];
  testToolDepends = [ sandwich ];
  description = "有線接続中はWiFiの接続を切るNetworkManagerのdispatcherスクリプト";
  license = lib.meta.getLicenseFromSpdxId "GPL-2.0-or-later";
  mainProgram = "wifi-wired-exclusive";
}
