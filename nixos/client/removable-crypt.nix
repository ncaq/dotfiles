{
  imports = [ ../../pkgs/removable-crypt/module.nix ];

  programs.removable-crypt = {
    enable = true;
    devices = {
      gideon = {
        deviceId = "usb-USB_SanDisk_3.2Gen1_03005417112725151804-0:0-part1";
        # 主に使うのはgideonで、two-thousandはgideonが壊れた時に取り出すためのバックアップ。
        backupTarget = "two-thousand";
      };
      two-thousand.deviceId = "usb-JetFlash_Transcend_32GB_25XSK57XTBIHQODC-0:0-part1";
    };
  };
}
