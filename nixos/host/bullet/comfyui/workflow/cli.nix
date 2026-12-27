# 宣言したワークフローを`comfy-<名前>`のコマンドとして使えるようにする。
{
  config,
  lib,
  pkgs,
  ...
}:
let
  inherit (pkgs) comfy-cli comfy-workflow;

  # ソケットアクティベーションのプロキシがホスト側で待ち受けているので、
  # コンテナのアドレスではなくループバックを指す。
  authority = "localhost:${toString config.containers.comfyui.config.services.comfyui.port}";

  mkCommand =
    name: workflow:
    comfy-workflow.mkCommand {
      inherit name workflow authority;
      inherit (config.local.comfyui) outputDir;
    };
in
{
  environment.systemPackages = [
    # ワークフローを投げる以外の用途でも公式CLIを直接使えるようにしておく。
    comfy-cli
  ]
  ++ lib.mapAttrsToList mkCommand config.local.comfyui.workflows;
}
