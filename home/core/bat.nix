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
        # rustupのツールチェインとは別に入るが、
        # このシステムが使うものとしてはnixで管理したい。
        # コンパイラが入っていてもセキュリティ上の問題はないので、
        # `withRustFmt = false`で外すことはしない。
        prettybat
      ]
    );
  };
}
