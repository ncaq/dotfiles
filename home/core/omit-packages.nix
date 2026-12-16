# 環境ごとに入れないパッケージの名前。
#
# MuseのVMのようにストアを置ける容量が限られた環境で、
# 使わない大きなパッケージを外すために使います。
# `home.packages`は他のモジュールの値と合わさるリストで、
# 後から要素を取り除く手段が無いので、
# パッケージを並べているモジュールが`lib.getName`の名前で照合して外します。
# 照合しているのは`lsp.nix`と`bat.nix`のパッケージだけです。
{ lib, ... }:
{
  options.local.omitPackages = lib.mkOption {
    type = lib.types.listOf lib.types.str;
    default = [ ];
    description = "入れないパッケージの`lib.getName`の名前。";
  };
}
