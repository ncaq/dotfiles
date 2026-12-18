# cabal2nixが`muse-tunnel-connect.cabal`から生成する式。
# 手で書き換えずに`nix fmt`で生成し直す。
{
  mkDerivation,
  base,
  base64-bytestring,
  bytestring,
  himari,
  lib,
  megaparsec,
  modern-uri,
  network,
  process,
  sandwich,
  text,
}:
mkDerivation {
  pname = "muse-tunnel-connect";
  version = "0.1.0.0";
  src = ./.;
  isLibrary = true;
  isExecutable = true;
  libraryHaskellDepends = [
    base
    base64-bytestring
    bytestring
    himari
    megaparsec
    modern-uri
    network
    text
  ];
  executableHaskellDepends = [
    base
    himari
  ];
  testHaskellDepends = [
    base
    bytestring
    himari
    modern-uri
    network
    process
    sandwich
    text
  ];
  testToolDepends = [ sandwich ];
  description = "MuseのVMからtailnetのマシンへ届くためのHTTP CONNECTヘルパ";
  license = lib.meta.getLicenseFromSpdxId "Apache-2.0";
  mainProgram = "muse-tunnel-connect";
}
