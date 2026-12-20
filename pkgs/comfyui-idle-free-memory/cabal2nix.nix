# cabal2nixが`comfyui-idle-free-memory.cabal`から生成する式。
# 手で書き換えずに`nix fmt`で生成し直す。
{
  mkDerivation,
  base,
  himari,
  http-client,
  http-conduit,
  lib,
  sandwich,
}:
mkDerivation {
  pname = "comfyui-idle-free-memory";
  version = "0.1.0.0";
  src = ./.;
  isLibrary = true;
  isExecutable = true;
  libraryHaskellDepends = [
    base
    himari
    http-client
    http-conduit
  ];
  executableHaskellDepends = [
    base
    himari
  ];
  testHaskellDepends = [
    base
    himari
    http-client
    http-conduit
    sandwich
  ];
  testToolDepends = [ sandwich ];
  description = "アイドル中のComfyUIにメモリを解放させる常駐プロセス";
  license = lib.meta.getLicenseFromSpdxId "GPL-3.0-or-later";
  mainProgram = "comfyui-idle-free-memory";
}
