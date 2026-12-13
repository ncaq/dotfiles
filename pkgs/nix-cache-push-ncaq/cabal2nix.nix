# cabal2nixが`nix-cache-push-ncaq.cabal`から生成する式。
# 手で書き換えずに`nix fmt`で生成し直す。
{
  mkDerivation,
  base,
  himari,
  lib,
  megaparsec,
  sandwich,
  text,
  typed-process,
  unix,
}:
mkDerivation {
  pname = "nix-cache-push-ncaq";
  version = "0.1.0.0";
  src = ./.;
  isLibrary = true;
  isExecutable = true;
  libraryHaskellDepends = [
    base
    himari
    megaparsec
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
    unix
  ];
  testToolDepends = [ sandwich ];
  description = "認証トークンを復号して自分のNixのバイナリキャッシュへ転送するラッパ";
  license = lib.meta.getLicenseFromSpdxId "Apache-2.0";
}
