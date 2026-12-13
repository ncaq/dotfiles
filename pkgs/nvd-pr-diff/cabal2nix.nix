# cabal2nixが`nvd-pr-diff.cabal`から生成する式。
# 手で書き換えずに`nix fmt`で生成し直す。
{
  mkDerivation,
  base,
  containers,
  himari,
  http-conduit,
  lib,
  sandwich,
  text,
}:
mkDerivation {
  pname = "nvd-pr-diff";
  version = "0.1.0.0";
  src = ./.;
  isLibrary = true;
  isExecutable = true;
  libraryHaskellDepends = [
    base
    containers
    himari
    http-conduit
    text
  ];
  executableHaskellDepends = [
    base
    himari
  ];
  testHaskellDepends = [
    base
    containers
    himari
    sandwich
    text
  ];
  testToolDepends = [ sandwich ];
  description = "baseとPRのNixOSのクロージャの差分をnvdの形でPRコメントとして投稿する";
  license = lib.meta.getLicenseFromSpdxId "Apache-2.0";
  mainProgram = "nvd-pr-diff";
}
