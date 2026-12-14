{
  lib,
  pkgs,
  isSmallStorage,
  ...
}:
{
  programs.bat = {
    enable = true;
    config = {
      theme = "ansi";
      style = "grid,header,snip";
    };
    extraPackages =
      with pkgs.bat-extras;
      [
        batdiff
        batgrep
        batman
        batpipe
        batwatch
      ]
      # prettybatはrustfmtを依存に持ち、
      # そこからnixpkgsのrustcとcargoがクロージャに入る。
      # Rustのツールチェインはrustupでも入れているが、
      # それは外部のOSSがrustupを前提にしているからで、
      # このシステムとしてはnixで管理したい。
      # コンパイラが入っていてもセキュリティ上の問題はないので、
      # `withRustFmt = false`で外すことはしない。
      # 各言語のフォーマッタを引き連れて大きいので、ストレージの小さい環境では入れない。
      ++ lib.optional (!isSmallStorage) prettybat;
  };
}
