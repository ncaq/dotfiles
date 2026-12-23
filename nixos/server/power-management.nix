# サーバの性能をあまり犠牲にしないで電力をある程度節約します。
{
  config,
  lib,
  pkgs,
  ...
}:
{
  powerManagement = {
    enable = true;
    # `powersave`にする理由は`nixos/desktop/power-management.nix`と同じです。
    cpuFreqGovernor = "powersave";
    # `powertop.enable`の`powertop --auto-tune`は使いません。
    # 省電力のための値を一括で書き込むので、
    # SATAのLPMのように他の設定と衝突することがあり、
    # 版が上がって書き込む値が増えるたびに衝突しないか確かめる必要があります。
    # https://github.com/ncaq/dotfiles/issues/1903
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
  # デスクトップと同じくEPPの設定はpower-profiles-daemonに任せます。
  services.power-profiles-daemon.enable = true;
  # upstreamのユニットは`WantedBy=graphical.target`ですが、
  # サーバはヘッドレスで`multi-user.target`までしか到達しないため、
  # そのままでは自動起動しません。
  systemd.services.power-profiles-daemon.wantedBy = [ "multi-user.target" ];
  # 消費電力を手で調べるための`powertop`です。
  environment.systemPackages = [ pkgs.powertop ];
}
