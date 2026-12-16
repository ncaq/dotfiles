{ pkgs, ... }:
{
  home.packages = with pkgs; [
    android-fetch-hardware
    android-tools
    ddcutil
    efibootmgr
    i2c-tools
    lshw
    pc-fetch-hardware
    pciutils
    rwedid
    usbutils
    v4l-utils
  ];
}
