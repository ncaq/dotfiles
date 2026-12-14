{
  pkgs,
  lib,
  isSmallStorage,
  ...
}:
let
  yamlFormat = pkgs.formats.yaml { };
  stackConfig = {
    system-ghc = true;
    install-ghc = false;
    ghc-options = {
      "$everything" = "-haddock";
    }; # for HLS.
    templates = {
      params = {
        author-email = "ncaq@ncaq.net";
        author-name = "ncaq";
        github-username = "ncaq";
        scm-init = "git";
      };
    };
    color = "auto";
    stack-colors = lib.concatStringsSep ":" [
      "error=31"
      "good=32"
      "shell=35"
      "dir=34"
      "recommendation=32"
      "target=95"
      "module=35"
      "package-component=95"
      "secondary=92"
      "highlight=32"
    ];
  };
in
{
  home = {
    # GHCとHaskell Language Serverなどはクロージャが大きいので、ストレージの小さい環境では入れません。
    # stackの設定はリポジトリのdevShellから入れたstackでも読まれるので、どの環境でも置きます。
    packages = lib.optionals (!isSmallStorage) (
      (with pkgs; [
        cabal-install
        fourmolu
        ghc
        hlint
        hpack
        pandoc
        stack
        stylish-haskell
      ])
      ++ (with pkgs.haskellPackages; [
        cabal-fmt
        cabal-gild
        cabal-plan
        implicit-hie
        uniq-deep
      ])
    );

    file.".stack/config.yaml".source = yamlFormat.generate "stack-config" stackConfig;
  };
}
