{
  pkgs,
  lib,
  config,
  ...
}:
let
  wifiWiredExclusive = pkgs.wifi-wired-exclusive.override {
    networkmanager = config.networking.networkmanager.package;
  };
in
{
  networking.networkmanager.dispatcherScripts = [
    {
      source = lib.getExe wifiWiredExclusive;
      type = "basic";
    }
  ];
}
