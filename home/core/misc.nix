{ pkgs, ... }:
{
  home.packages = with pkgs; [
    bubblewrap
    hyperfine
    openssl
    renovate
    sbctl
    sqlite
    strace
    trash-cli
    wl-clipboard
  ];
}
