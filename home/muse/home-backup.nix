# MuseのVMのホームを、seminarの上の作業環境のynspiseへ流し込む`muse-home-backup`を入れます。
#
# MuseのVMのホームはbtrfsの上にoverlayが被さっていて、
# サブボリュームを作れないので、VMの中ではスナップショットを取れません。
# そこで、ynspiseの同じパスへ最新の状態をrsyncで流し込むだけにして、
# 履歴はseminarがynspiseの残すディレクトリごと取るスナップショットに任せます。
# スナップショットはnoaへ転送されて、ynspiseの`/.snapshots`から読み取り専用で見えます。
# 仕組みは`nixos/host/seminar/ynspise.nix`の「スナップショット」に書いています。
#
# VMに与える権限は、元から持っているynspiseへのsshとsudoだけで済みます。
# 経緯は https://github.com/ncaq/dotfiles/issues/2078 に書いています。
#
# VMにはユーザのsystemdが無いので、定期的な実行はMuseの側のcronに任せます。
# 頻度は状況に応じて調整するので、ここには具体的な数値は書きません。
# 初回は数十GBを送るので、cronに任せる前に手で一度実行して、
# 差分だけになるのを確かめてください。
{ config, pkgs, ... }:
{
  home.packages = [
    (pkgs.muse-home-backup.override { inherit (config.home) homeDirectory; })
  ];
}
