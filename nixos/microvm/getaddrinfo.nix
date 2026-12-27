# 全てのmicroVMの中のglibcに、IPv6の宛先を先に並べさせます。
# 理由と表の中身は`nixos/core/machine-getaddrinfo-label.nix`に書いています。
{ lib, machineGetaddrinfoLabel, ... }:
{
  options.microvm.vms = lib.mkOption {
    type = lib.types.attrsOf (
      lib.types.submodule {
        config.config.networking.getaddrinfo.label = machineGetaddrinfoLabel;
      }
    );
  };
}
