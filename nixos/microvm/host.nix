# microvm.nixのホスト側のモジュール。
# この層の他のファイルは、これが宣言する`microvm.vms`などのオプションを前提にしているので、
# ホストが別に取り込まなくても`nixos/microvm`を読み込むだけで揃うようにここで取り込む。
# コンテナの分と別の層にしているのも、これらのオプションがこのモジュールを取り込んだホストにしか無いため。
{ inputs, ... }:
{
  imports = [ inputs.microvm.nixosModules.host ];
}
