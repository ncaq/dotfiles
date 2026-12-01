{ pkgs, ... }:
let
  # nixpkgs 26.11のGHCが同梱する`time`や`Cabal-syntax`が、
  # hadolintの依存の`language-docker`と`spdx`の版の上限を超えていてビルドできない。
  # 上流が上限を上げるまで、上限を外してビルドする。
  hadolint =
    let
      inherit (pkgs.haskell.lib.compose) doJailbreak;
      haskellPackages = pkgs.haskellPackages.override {
        overrides = _final: prev: {
          language-docker = doJailbreak prev.language-docker;
          spdx = doJailbreak prev.spdx;
        };
      };
    in
    pkgs.haskell.lib.compose.justStaticExecutables haskellPackages.hadolint;
in
{
  # Dockerクライアント設定(~/.docker/config.jsonとDOCKER_CONFIG)を
  # home-managerで宣言的に管理する。
  # このモジュールはパッケージを入れないのでdocker-clientは別途入れる。
  # config.jsonがNixストアへの読み取り専用リンクになるため、
  # docker loginが必要になったらsettings.credsStoreでcredential helperを宣言する。
  programs.docker-cli.enable = true;

  home.packages = [
    pkgs.act
    pkgs.docker-client # clientOnlyなdockerパッケージ。buildx(BuildKit)とcomposeプラグイン同梱。
    hadolint
  ];
}
