# サーバの性能をあまり犠牲にしないで電力をある程度節約します。
{
  config,
  lib,
  pkgs,
  ...
}:
{
  powerManagement = {
    # デフォルトで`enable`ですが、
    # わかりやすさのために明示的に有効にします。
    enable = true;
    # amd-pstate-eppドライバではgovernorは`performance`と`powersave`の2択で、
    # カーネルデフォルトは`performance`です。
    # `performance`だとEPP(Energy Performance Preference)も`performance`に固定されます。
    # `powersave`でもクロック制御はCPUが自律的に行い、
    # EPPはそのヒントでしかないので、
    # 性能が低く固定されるわけではありません。
    cpuFreqGovernor = "powersave";
    powertop = {
      # USBデバイスはサーバには常時接続していないので、
      # powertopがUSBデバイスをスリープさせることには問題はありません。
      enable = true;
      # powertopの`--auto-tune`はSATAのLPMも`med_power_with_dipm`にするので、
      # 終わった後に下のSATAのLPMのudevルールをかけ直して戻します。
      postStart = ''
        ${lib.getExe' config.systemd.package "udevadm"} trigger --settle --action=add --subsystem-match=scsi_host
      '';
    };
  };
  # SATAのLPMを省電力にすると、
  # HDDのリンクがリセットを繰り返して、
  # RAIDからディスクが脱落することがあります。
  # seminarでは`med_power_with_dipm`の間に、
  # 8日で3台合わせて80回以上リセットが起きて、
  # 最後には1台が脱落しました。
  # 同じ症状がWDのHDDで報告されていて、
  # `max_performance`にすると収まっています。
  # https://discussion.fedoraproject.org/t/fc44-problem-with-link-power-management-policy-type-med-power-with-dipm-on-wd-gold-hdd/190748
  # https://github.com/ncaq/dotfiles/issues/1732
  #
  # `powerManagement.scsiLinkPolicy`は使わずにudevルールを自分で書きます。
  # あちらは全てのSCSIのホストへ書き込むので、
  # SATAコントローラが実装していないポートでも書き込みに失敗して警告を出します。
  # seminarのチップセットのSATAコントローラは6ポート分のうち4ポートだけを実装していて、
  # 残りの2つをカーネルはLPMを持たないダミーのポートにします。
  # `link_power_management_supported`はカーネルが書き込みを受け付けるかと同じ判定なので、
  # これが`1`のポートにだけ書き込みます。
  services.udev.extraRules = ''
    SUBSYSTEM=="scsi_host", ACTION=="add", KERNEL=="host*", ATTR{link_power_management_supported}=="1", ATTR{link_power_management_policy}="max_performance"
  '';
  assertions = [
    {
      # 属性が無いとルールがどのポートにも当たらず、LPMが省電力のまま残ります。
      assertion = lib.versionAtLeast config.boot.kernelPackages.kernel.version "6.17";
      message = "SATAのLPMのudevルールが使う`link_power_management_supported`はLinux 6.17以降にしかありません。";
    }
  ];
  # governorが`powersave`でもEPPはファームウェアの初期値のまま残り、
  # seminarでは`performance`になっていて、
  # アイドル時でもコアが最大クロック近くまでブーストしていました。
  # desktopと同様にEPPの設定はpower-profiles-daemonに任せて、
  # デフォルトの`balanced`プロファイルでEPPを`balance_performance`にします。
  services.power-profiles-daemon.enable = true;
  # upstreamのユニットは`WantedBy=graphical.target`ですが、
  # サーバはヘッドレスで`multi-user.target`までしか到達しないため、
  # そのままでは自動起動しません。
  systemd.services.power-profiles-daemon.wantedBy = [ "multi-user.target" ];
  # `powertop`
  environment.systemPackages = [ pkgs.powertop ];
}
