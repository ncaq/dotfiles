# backlog-mcp-server - Backlog MCP Server
# https://github.com/nulab/backlog-mcp-server
# Nulab公式のBacklog用MCPサーバです。
#
# 上流はpnpmで依存を管理しています。
# 上流のDockerfileと同じく、
# ビルドした後に本番の依存だけを残して`build`と`package.json`と並べます。
# `build/index.js`が`../package.json`を読むので`package.json`も必要です。
{
  lib,
  stdenv,
  fetchFromGitHub,
  fetchPnpmDeps,
  makeBinaryWrapper,
  nodejs,
  pnpm_10_latest,
  pnpmConfigHook,
}:
let
  # 上流の`packageManager`がpnpm 10を指定しています。
  # `pnpm_10`は互換のため古い版に固定されていて脆弱性があるので、
  # pnpm 10の最新版を使います。
  pnpm = pnpm_10_latest;
in
stdenv.mkDerivation (finalAttrs: {
  pname = "backlog-mcp-server";
  version = "0.24.0";

  src = fetchFromGitHub {
    owner = "nulab";
    repo = "backlog-mcp-server";
    tag = "v${finalAttrs.version}";
    hash = "sha256-TbwnCR7wcwspmWKIjf47olSPcBzCdcyClQgCVYEO9sU=";
  };

  pnpmDeps = fetchPnpmDeps {
    inherit (finalAttrs) pname version src;
    inherit pnpm;
    fetcherVersion = 5;
    hash = "sha256-u+TXRzsA6K5t64mtzUl9ddcK5VVuTypjh6TsbuKYdaM=";
  };

  nativeBuildInputs = [
    makeBinaryWrapper
    nodejs
    pnpm
    pnpmConfigHook
  ];

  buildPhase = ''
    runHook preBuild
    pnpm run build
    runHook postBuild
  '';

  installPhase = ''
    runHook preInstall

    CI=true pnpm prune --prod
    mkdir -p $out/lib/backlog-mcp-server
    cp -r build node_modules package.json $out/lib/backlog-mcp-server/
    makeWrapper ${lib.getExe nodejs} $out/bin/backlog-mcp-server \
      --add-flags "$out/lib/backlog-mcp-server/build/index.js"

    runHook postInstall
  '';

  meta = {
    description = "Backlog MCP Server - Official MCP server for Backlog by Nulab";
    homepage = "https://github.com/nulab/backlog-mcp-server";
    license = lib.licenses.mit;
    mainProgram = "backlog-mcp-server";
  };
})
