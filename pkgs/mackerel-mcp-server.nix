# mackerel-mcp-server - Mackerel MCP Server
# https://github.com/mackerelio-labs/mcp-server
# Mackerel公式のMCPサーバです。
{
  lib,
  buildNpmPackage,
  fetchFromGitHub,
}:
buildNpmPackage rec {
  pname = "mackerel-mcp-server";
  version = "0.11.2";

  src = fetchFromGitHub {
    owner = "mackerelio-labs";
    repo = "mcp-server";
    tag = "v${version}";
    hash = "sha256-l15hIIKuPV0LesjIudxm65pgkbJD/Efb32Jq++EnUls=";
  };

  npmDepsHash = "sha256-Gz0F++LbGAw+FTcthCdjUzVRp9l8vsxZAa92Cx68Kiw=";

  meta = {
    description = "A Model Context Protocol server for interacting with Mackerel";
    homepage = "https://github.com/mackerelio-labs/mcp-server";
    license = lib.licenses.asl20;
    mainProgram = "mcp-server";
  };
}
