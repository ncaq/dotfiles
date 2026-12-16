# ユーザの`nix.conf`に書くNixの設定。
#
# システムの設定は環境ごとに違い、
# MuseのVMのように`/etc/nix/nix.conf`を持たない環境もあるので、
# どの環境でも要る設定はユーザの`nix.conf`にも書きます。
{ lib, pkgs, ... }:
{
  nix = {
    # home-managerは`nix.package`が無いと`nix.conf`を生成しません。
    # NixOSではシステムのNixが入り、MuseのVMでは`home/muse/nix-daemon.nix`が決めるので、
    # どちらも決めない環境のためだけの既定値です。
    # 設定の生成と検査に使うだけで、このNixをプロファイルへは入れません。
    package = lib.mkDefault pkgs.nix;
    settings = {
      # このリポジトリの前提であるNix Flakesと、それを扱う`nix`コマンド。
      # システムで有効にしている他の機能を消さないように、`extra-`で足します。
      extra-experimental-features = [
        "nix-command"
        "flakes"
      ];
    };
  };
}
