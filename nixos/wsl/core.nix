{
  lib,
  config,
  inputs,
  username,
  ...
}:
let
  cfg = config.wsl;
in
{
  imports = [ inputs.nixos-wsl.nixosModules.default ];

  options.wsl = {
    windowsUserHome = lib.mkOption {
      type = lib.types.str;
      default = "${cfg.wslConf.automount.root}/c/Users/${cfg.defaultUser}";
      description = "Windows user home directory path as seen from WSL.";
    };
    windowsAppData = lib.mkOption {
      type = lib.types.str;
      default = "${cfg.windowsUserHome}/AppData/Roaming";
      description = "Windows AppData/Roaming directory path as seen from WSL.";
    };
  };

  config = {
    wsl = {
      enable = true;

      defaultUser = username;
      wslConf.user.default = username;

      docker-desktop.enable = true;

      useWindowsDriver = true;
    };

    # NixOS-WSLはfirewallのユニットを止めるだけで、
    # `networking.firewall.enable`は既定のtrueのまま残す。
    # そのままだとルールは読み込まれないのに、
    # iptablesのバックエンドのスクリプトが生成されて`iptables`もシステムに入る。
    # ネイティブLinuxと同じくnftablesのバックエンドにすると、
    # NixOS-WSLが止めない`nftables.service`がルールを読み込んでしまう。
    # 実際の状態に合わせてfirewallごと無効にして、
    # `nixos/core/nftables.nix`が既定で有効にするnftablesのバックエンドも切る。
    networking = {
      firewall.enable = false;
      nftables.enable = false;
    };
  };
}
