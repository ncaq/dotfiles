# MuseのVMではpasswd上のホームが`/root`で、
# 実際のホーム`/home/hatch`と食い違います。
# sshはpasswd上のホームの`.ssh/config`を読むため、
# home-managerが置いた設定が読まれません。
# git経由のsshだけでも設定ファイルを指定して読ませます。
# sshを直接叩く時は`-F`を付けてください。
{ config, ... }:
{
  programs.git.settings.core.sshCommand = "ssh -F ${config.home.homeDirectory}/.ssh/config";
}
