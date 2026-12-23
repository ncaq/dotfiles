{ pkgs, ... }:
{
  # `~/.docker/config.json`がstoreへの読み取り専用のリンクになるので、
  # `docker login`が要る時は`settings.credsStore`でcredential helperを宣言する。
  programs.docker-cli.enable = true;

  home.packages = with pkgs; [
    act
    # `programs.docker-cli`はパッケージを入れないので、ここで入れる。
    docker-client # clientOnlyなdockerパッケージ。buildx(BuildKit)とcomposeプラグイン同梱。
    hadolint
  ];
}
