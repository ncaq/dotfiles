# ユーザの`nix.conf`に書くNixの設定。
#
# システムの設定は環境ごとに違い、
# MuseのVMのように`/etc/nix/nix.conf`を持たない環境もあるので、
# どの環境でも要る設定はユーザの`nix.conf`にも書きます。
{
  lib,
  pkgs,
  localLib,
  ...
}:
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
      # キャッシュサーバの設定がシステムにしか無いと、
      # NixOSでない環境ではcache.nixos.orgしか使えず、
      # このリポジトリのキャッシュにあるものも手元でビルドすることになります。
      # NixOSではシステムの一覧(niks3-privateを含む)を置き換えないように、`extra-`で足します。
      # 同じURLがシステムとユーザの両方にあっても、Nixは1つの問い合わせ先として扱います。
      # URLと鍵は`lib/nix-caches.nix`に書いています。
      #
      # ユーザの設定がそのまま効くのは、
      # MuseのVMやNix-on-Droidのようにnix-daemonを使わない環境と、
      # 信頼されたユーザとしてnix-daemonを使うNixOSです。
      # NixOSでない環境で信頼されないユーザとしてnix-daemonを使うと、
      # `extra-substituters`のうちnix-daemonが知らないURLは捨てられ、
      # `extra-trusted-substituters`と`extra-trusted-public-keys`はrestricted settingとして捨てられます。
      # 今はそのような環境で使っていないので扱いません。
      # 出てきた時に`install.sh`の`--extra-conf`でnix-daemonの側へ足すかを考えます。
      extra-substituters = map (cache: cache.url) localLib.nixCaches.public;
      # CUDAのキャッシュのように使うリポジトリの`nixConfig`で有効にするものです。
      # NixOSの`nixos/core/nix-daemon.nix`と同じく、既定では問い合わせずに有効にできるようにだけしておきます。
      extra-trusted-substituters = map (cache: cache.url) localLib.nixCaches.optIn;
      extra-trusted-public-keys = map (cache: cache.key) (
        localLib.nixCaches.public ++ localLib.nixCaches.optIn
      );
      # 他のリポジトリのflakeの`nixConfig`を確認せずに受け入れます。
      # 受け入れないとそのリポジトリが宣言したキャッシュが無視されて、
      # キャッシュにあるはずのものが手元のビルドになります。
      # 端末の無いコーディングエージェントからは受け入れるかを答えられません。
      # NixOSでは`nixos/core/nix-daemon.nix`で同じく受け入れていて、
      # 信頼できるユーザとして動くので、受け入れられる設定の範囲はそちらと変わりません。
      accept-flake-config = true;
      # 一部のキャッシュサーバが落ちていたり届かなかったりしても、ビルドが極端に遅くならないようにします。
      # 理由は`nixos/core/nix-daemon.nix`の`fallback`のコメントに書いています。
      fallback = true;
    };
  };
}
