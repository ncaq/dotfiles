# コンテナを実機と同じ`privateUsers = "pick"`のまま起動できるように、
# テストVMの`/nix/store`をidmapped mountできるファイルシステムにします。
{ lib, config, ... }:
{
  # 要るのはコンテナを起動する時だけなので、コンテナを持つホストに限ります。
  config = lib.mkIf (config.containers != { }) {
    # `pick`のコンテナには、nspawnが`/nix/store`をidmapped mountで渡します。
    # テストVMはホストのストアをvirtiofsで共有していて、
    # virtiofsはLinux 6.12からidmapped mountに対応しています。
    # しかし既定ではその上にtmpfsをoverlayfsで重ねて書き込めるようにしていて、
    # overlayfsはidmapped mountに対応しないので、コンテナが起動に失敗します。
    # `writableStore`を無効にすると、`/nix/store`はvirtiofsのマウントそのものになります。
    #
    # `virtualisation.useNixStoreImage`でストアをerofsのイメージにしても、idmapped mountはできます。
    # しかしイメージはテストのたびに構成のクロージャ全体から作られます。
    # bulletのクロージャはモデルの重みを含んで150GiBを超えるので、
    # ブートでは読まれないモデルを書き出すだけで、CIのブートテストに10分近くかかります。
    # virtiofsはホストのストアをそのまま見せるだけなので、クロージャの大きさに時間が左右されません。
    virtualisation.writableStore = false;

    # ストアが読み取り専用なので、
    # Nixはストアに`.links`を作れずにストアを開けず、
    # ストアのパスをデータベースへ登録する`register-nix-paths.service`は必ず失敗します。
    # 失敗するユニットを残さないように止めます。
    # テストVMの中でNixのデータベースを使うテストはありません。
    systemd.services.register-nix-paths.enable = false;
    # nspawnはコンテナへデータベースのディレクトリを渡すので、
    # 登録しなくてもディレクトリは要ります。
    #
    # プロファイルのディレクトリも、実機ではNixが作っているものです。
    # 構成をホストの外に持つコンテナの最初の世代を置くユニットが、
    # 書き込める場所としてこのディレクトリを指すので、無いとユニットが起動できません。
    systemd.tmpfiles.rules = [
      "d /nix/var/nix/db 0755 root root -"
      "d /nix/var/nix/profiles 0755 root root -"
    ];
  };
}
