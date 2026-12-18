/**
  隔離したマシン(コンテナとmicroVM)を、種類を問わずに扱うための一覧。

  このディレクトリのモジュールは、
  `containers`や`microvm.vms`を直接読まずに、この一覧だけを読む。
  マシンの種類ごとの事情は、
  それぞれの層(`nixos/container`と`nixos/microvm`)が自分のマシンを登録する時に値へ畳み込む。
  新しい種類のマシンを足す時も、ここへ登録すれば出口の制限やログの受け取りがそのまま効く。

  属性名はマシンの名前で、
  `local.machineEgress`や`machineAddresses`の属性名と同じものを指す。
  コンテナとmicroVMで同じ名前を登録すると、
  `logSocket`の定義が食い違って評価が止まる。
  名前からログの場所や出口の方針を決めているので、重ならないようにする。
*/
{ lib, ... }:
{
  options.local.machines = lib.mkOption {
    type = lib.types.attrsOf (
      lib.types.submodule {
        options = {
          networked = lib.mkOption {
            type = lib.types.bool;
            description = ''
              ホストを経由して外へ転送されるパケットを出せるか。
              出せるマシンには`local.machineEgress`で出口の方針の宣言を要求する。
            '';
          };
          interface = lib.mkOption {
            type = lib.types.nullOr lib.types.str;
            default = null;
            description = ''
              このマシンからのパケットが入ってくるホスト側のインタフェース名を、種類から導ける時の値。
              `local.machineEgress.<name>.interface`の既定値になる。
              導けない時は`null`にして、`local.machineEgress`の側で明示させる。
            '';
          };
          logSocket = lib.mkOption {
            type = lib.types.str;
            description = ''
              マシンの中のjournalを受ける、ホスト側のUNIXソケットのパス。
              マシンの中から届くように繋ぐのは、登録する層の仕事。
            '';
          };
        };
      }
    );
    default = { };
    description = "コンテナとmicroVMを、種類を問わずに扱うための一覧。";
  };
}
