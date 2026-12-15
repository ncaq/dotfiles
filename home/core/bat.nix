{
  config,
  lib,
  pkgs,
  ...
}:
{
  programs.bat = {
    enable = true;
    config = {
      theme = "ansi";
      style = "grid,header,snip";
    };
    # `local.omitPackages`に書いた名前のものは入れません(`omit-packages.nix`)。
    extraPackages = lib.filter (package: !lib.elem (lib.getName package) config.local.omitPackages) (
      with pkgs.bat-extras;
      [
        batdiff
        batgrep
        batman
        batpipe
        batwatch
        # prettybatはrustfmtを依存に持ち、
        # そこからnixpkgsのrustcとcargoがクロージャに入る。
        # Rustのツールチェインはrustupでも入れているが、
        # それは外部のOSSがrustupを前提にしているからで、
        # このシステムとしてはnixで管理したい。
        # コンパイラが入っていてもセキュリティ上の問題はないので、
        # `withRustFmt = false`で外すことはしない。
        prettybat
      ]
    );
  };
}
