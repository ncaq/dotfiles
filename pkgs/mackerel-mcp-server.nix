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
  version = "0.11.1";

  src = fetchFromGitHub {
    owner = "mackerelio-labs";
    repo = "mcp-server";
    tag = "v${version}";
    hash = "sha256-n+V7pEcyEjAeBx5hD8msDq1ok61LqJV0UT3y21R+/ZI=";
  };

  npmDepsHash = "sha256-ntsh/tVP7YxXZ8ypWtDfINdpSxuYFKljTpRsljA5qj8=";

  meta = {
    description = "A Model Context Protocol server for interacting with Mackerel";
    homepage = "https://github.com/mackerelio-labs/mcp-server";
    license = lib.licenses.asl20;
    mainProgram = "mcp-server";
  };
}
