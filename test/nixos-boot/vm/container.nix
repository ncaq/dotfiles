# コンテナを実機と同じ`privateUsers = "pick"`のまま起動できるように、
# テストVMの`/nix/store`をidmapped mountできるファイルシステムにします。
#
# `pick`のコンテナには、nspawnが`/nix/store`をidmapped mountで渡します。
# 既定のテストVMの`/nix/store`は、ホストのストアを9pで共有したものへtmpfsをoverlayfsで重ねたもので、
# 9pもoverlayfsもidmapped mountに対応しないので、コンテナが起動に失敗します。
# ストアのイメージを使うと、`/nix/store`はerofsのイメージのbind mountになります。
# erofsはLinux 5.19からidmapped mountに対応しています。
#
# イメージを使うと`writableStore`の既定値が偽になり、overlayfsは重なりません。
# 重ねるとidmapped mountできなくなるので、有効にしないでください。
#
# イメージはVMを起動する直前にテストのたびに、構成のclosure全体から作られます。
# その分だけテストが遅くなり、closureと同じくらいの大きさのファイルがビルドの作業ディレクトリへ書かれます。
# 要るのはコンテナを起動する時だけなので、コンテナを持つホストに限ります。
{ lib, config, ... }:
{
  config = lib.mkIf (config.containers != { }) {
    virtualisation.useNixStoreImage = true;

    # ストアが読み取り専用なので、
    # Nixはストアに`.links`を作れずにストアを開けず、
    # ストアのパスをデータベースへ登録する`register-nix-paths.service`は必ず失敗します。
    # 失敗するユニットを残さないように止めます。
    # テストVMの中でNixのデータベースを使うテストはありません。
    systemd.services.register-nix-paths.enable = false;
    # nspawnはコンテナへデータベースのディレクトリを渡すので、
    # 登録しなくてもディレクトリは要ります。
    systemd.tmpfiles.rules = [ "d /nix/var/nix/db 0755 root root -" ];
  };
}
