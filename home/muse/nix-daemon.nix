# MuseのVMでNixをホームディレクトリ配下のストアで動かすための設定。
#
# MuseのVMは永続するのがホームディレクトリだけなので、
# `/nix`はホームディレクトリ配下へのシンボリックリンクにして、
# 論理的なストアの場所は`/nix/store`のままにします。
# ストアの場所そのものを変えるとbinary cacheが使えなくなるからです。
# 調査の経緯は https://github.com/ncaq/dotfiles/issues/2030 に書いています。
#
# インストーラが`/etc/nix`へ書く設定はVMの置き換えで消えるので、
# 必要な設定はホームディレクトリの`nix.conf`に置いて永続させます。
{ pkgs, ... }:
let
  # ランタイムが拡張属性を後から付けても、ストアへパスを追加できるようにしたNix。
  nixPackage = pkgs.nix-xattr-retry;
in
{
  nix = {
    package = nixPackage;
    settings = {
      # ランタイムがファイルへ非同期に付ける拡張属性は、
      # rootでも削除できないので正規化で剥がさずに残します。
      # `ignored-acls`に書くとNixの既定値を置き換えるので、`extra-`で既定値に足します。
      extra-ignored-acls = [
        "user.hatch_tainted"
        "user.hatch_tainted.n"
        "user.hatch_tainted.u"
      ];
      # `/nix`がホームディレクトリ配下へのシンボリックリンクなので、
      # ストアの経路にシンボリックリンクがあっても拒否しないようにします。
      allow-symlinked-store = true;
      # デーモンを使わずrootとして直接ビルドしますが、
      # ビルド用のユーザのグループを作っても永続しないので、
      # ビルドは呼び出したプロセスのまま行います。
      build-users-group = "";
      # ビルドを始める前に補助グループを落とそうとして、
      # user名前空間の中で`setgroups`が許されないと失敗します。
      # 呼び出したrootのままビルドするので落としても隔離にはならず、
      # 落とさないようにします。
      require-drop-supplementary-groups = false;
      # `runCommand`のような小さなビルドの導出は`allowSubstitutes`が偽で、
      # キャッシュに出力があっても取らずに手元でビルドします。
      # MuseのVMでは名前空間の制約でsandboxが使えず、
      # sandboxの外のビルドは`/nix`のシンボリックリンクの先の実体のパスを掴んで、
      # impure pathとして失敗することがあります。
      # `emacs-with-packages`がそうでした。
      # キャッシュにあるものは必ずキャッシュから取って、手元のビルドを避けます。
      always-allow-substitutes = true;
    };
  };

  # `nix`コマンドもパッチを当てたものに揃えます。
  home.packages = [ nixPackage ];
}
