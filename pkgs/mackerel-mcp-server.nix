# Mackerel公式のMCPサーバです。
{
  lib,
  buildNpmPackage,
  fetchFromGitHub,
}:
buildNpmPackage rec {
  pname = "mackerel-mcp-server";
  version = "0.11.3";

  src = fetchFromGitHub {
    owner = "mackerelio-labs";
    repo = "mcp-server";
    tag = "v${version}";
    hash = "sha256-Cf4TcRYcgdPs3yrii+YKk0nwsItByZB/vCd8IFCGKjg=";
  };

  npmDepsHash = "sha256-zz4I0om5ORpjLOozFgzNBreKqikajpSrHmSfsgEKXuQ=";

  meta = {
    description = "A Model Context Protocol server for interacting with Mackerel";
    homepage = "https://github.com/mackerelio-labs/mcp-server";
    license = lib.licenses.asl20;
    mainProgram = "mcp-server";
  };
}
