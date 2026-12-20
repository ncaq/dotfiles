# cabal2nixが`git-repo-subscribe.cabal`から生成する式。
# 手で書き換えずに`nix fmt`で生成し直す。
{
  mkDerivation,
  base,
  bytestring,
  containers,
  himari,
  lib,
  mtl,
  network,
  network-uri,
  optparse-applicative,
  sandwich,
  text,
  typed-process,
}:
mkDerivation {
  pname = "git-repo-subscribe";
  version = "0.3.0.0";
  src = ./.;
  isLibrary = true;
  isExecutable = true;
  libraryHaskellDepends = [
    base
    himari
    mtl
    network
    network-uri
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
    sandwich
    text
    typed-process
  ];
  testToolDepends = [ sandwich ];
  description = "Gitリポジトリをcloneして、安全な時だけfast-forwardで更新する";
  license = lib.meta.getLicenseFromSpdxId "GPL-2.0-or-later";
  mainProgram = "git-repo-subscribe";
}
