# MuseのVMが持つ鍵を`key/holders.json`の`muse`から引きます。
#
# スタンドアロンのhome-managerの構成では、
# NixOSのようにホスト名からholderを決めてくれるモジュールが無く、
# `mkLinuxHomeManager`もholderの名前を書かないので、ここで名乗ります。
# 名乗らないと鍵を持たないものとして扱われ、
# `home/core/git.nix`がコミットの署名を設定しません。
{
  local.keyHolder.name = "muse";
}
