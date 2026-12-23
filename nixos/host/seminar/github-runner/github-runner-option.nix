{ lib, ... }:
{
  # GitHub Actionsのランナのコンテナについて、
  # リポジトリと中のランナの名前をモジュールの外から参照できるようにします。
  # Caddy(`nixos/host/seminar/caddy.nix`)は、
  # これを読んでランナの中の名前をホストのCaddyへ向けます。
  # Mackerelのチェック(`nixos/host/seminar/mackerel.nix`)は、
  # これを読んでランナがGitHubに登録されているかを確かめます。
  # ブートテスト(`test/nixos-boot/script/github-runner-restart.nix`)は、
  # これを読んでランナのサービスが起動し直す対象になっていることを確かめます。
  # 値は`github-runner-x64.nix`が定義します。
  options.local.githubRunnerContainers = lib.mkOption {
    type = lib.types.attrsOf (
      lib.types.submodule {
        options = {
          repository = lib.mkOption {
            type = lib.types.str;
            description = "GitHub repository the runners of the container belong to, as OWNER/REPO";
          };
          runnerNames = lib.mkOption {
            type = lib.types.listOf lib.types.str;
            description = "Names under which the runners of the container register on GitHub";
          };
        };
      }
    );
    default = { };
    description = "GitHub Actions runner containers, keyed by container name";
  };
}
