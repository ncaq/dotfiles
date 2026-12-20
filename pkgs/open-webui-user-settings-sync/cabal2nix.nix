# cabal2nixが`open-webui-user-settings-sync.cabal`から生成する式。
# 手で書き換えずに`nix fmt`で生成し直す。
{
  mkDerivation,
  base,
  base64-bytestring,
  bytestring,
  himari,
  http-conduit,
  http-types,
  lib,
  sandwich,
  text,
  wai,
  warp,
}:
mkDerivation {
  pname = "open-webui-user-settings-sync";
  version = "0.1.0.0";
  src = ./.;
  isLibrary = true;
  isExecutable = true;
  libraryHaskellDepends = [
    base
    base64-bytestring
    bytestring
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
    bytestring
    himari
    http-types
    sandwich
    wai
    warp
  ];
  testToolDepends = [ sandwich ];
  description = "Open WebUIの利用者ごとの設定とプロフィールを宣言へ揃えるコマンド";
  license = lib.meta.getLicenseFromSpdxId "BSD-3-Clause";
  mainProgram = "open-webui-user-settings-sync";
}
