{ pkgs, lib, ... }:
{
  programs.ssh = {
    enable = true;
    package = pkgs.openssh; # システムのがない場合に備えて一貫してインストール指定。
    enableDefaultConfig = false;
    settings = {
      ${
        lib.concatStringsSep " " [
          "bullet"
          "creep"
          "seminar"
          "ssd0086-wsl"
          "ynspise"
        ]
      } =
        {
          User = "ncaq";
        };
    };
  };
  home.packages = with pkgs; [ mosh-prefer-ipv6 ];
}
