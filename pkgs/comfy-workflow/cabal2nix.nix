# cabal2nixが`comfy-workflow.cabal`から生成する式。
# 手で書き換えずに`nix fmt`で生成し直す。
{
  mkDerivation,
  base,
  himari,
  http-conduit,
  lib,
  optparse-applicative,
  random,
  sandwich,
  text,
}:
mkDerivation {
  pname = "comfy-workflow";
  version = "0.1.0.0";
  src = ./.;
  isLibrary = true;
  isExecutable = true;
  libraryHaskellDepends = [
    base
    himari
    http-conduit
    optparse-applicative
    random
    text
  ];
  executableHaskellDepends = [
    base
    himari
  ];
  testHaskellDepends = [
    base
    himari
    optparse-applicative
    sandwich
  ];
  testToolDepends = [ sandwich ];
  description = "ComfyUIのワークフローを名前付きのオプションで投げるコマンド";
  license = lib.meta.getLicenseFromSpdxId "GPL-3.0-or-later";
  mainProgram = "comfy-workflow";
}
