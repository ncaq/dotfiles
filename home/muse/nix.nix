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
      # 先頭の3つはNixの既定値で、設定すると既定値を置き換えるので並べ直しています。
      ignored-acls = [
        "security.csm"
        "security.selinux"
        "system.nfs4_acl"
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
    };
  };

  # `nix`コマンドもパッチを当てたものに揃えます。
  home.packages = [ nixPackage ];
}
