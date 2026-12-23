# MuseのVMが持つ鍵を`key/holders.json`の`muse`から引きます。
# 名乗らないと鍵を持たないものとして扱われ、
# `home/core/git.nix`がコミットの署名を設定しません。
{
  local.keyHolder.name = "muse";
}
