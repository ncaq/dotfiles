# cabal2nixが`tailscale-exit-node.cabal`から生成する式。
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
  pname = "tailscale-exit-node";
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
  description = "seminarへのレイテンシを見てTailscaleのexit nodeを切り替えるdispatcherスクリプト";
  license = lib.meta.getLicenseFromSpdxId "GPL-2.0-or-later";
  mainProgram = "tailscale-exit-node";
}
