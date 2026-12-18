# MuseのVMからgitでsshのリモートへ届くための設定。
{ config, pkgs, ... }:
{
  programs = {
    # MuseのVMではpasswd上のホームが`/root`で、
    # 実際のホーム`/home/hatch`と食い違います。
    # sshはpasswd上のホームの`.ssh/config`を読むため、
    # home-managerが置いた設定が読まれません。
    # git経由のsshだけでも設定ファイルを指定して読ませます。
    # sshを直接叩く時は`-F`を付けてください。
    git.settings.core.sshCommand = "ssh -F ${config.home.homeDirectory}/.ssh/config";

    # VMの外への直接のTCP接続はプロキシに阻まれるので、
    # Forgejoへはtailnet用プロキシ経由のCONNECTで届きます。
    ssh.settings."ssh.forgejo.ncaq.net".ProxyCommand =
      "${pkgs.muse-tunnel-connect}/bin/muse-tunnel-connect %h %p";
  };
}
