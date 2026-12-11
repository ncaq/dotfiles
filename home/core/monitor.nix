{ pkgs, ... }:
{
  programs.htop = {
    enable = true;
    settings = {
      # NixOSのプロセスは`/nix/store/...`のフルパスで起動されることが多く、
      # Command列が長くなってプログラム名が読みにくくなるため、
      # argv[0]のディレクトリ部分を省いて表示する。
      show_program_path = false;
    };
  };

  home.packages = with pkgs; [
    atop
    iotop
    lsof
    procps
    pstree
    sysstat
  ];
}
