# コンテナを実機と同じ`privateUsers = "pick"`のまま起動できるように、
# テストVMの`/nix/store`をidmapped mountできるファイルシステムにします。
#
# `pick`のコンテナには、nspawnが`/nix/store`をidmapped mountで渡します。
# 既定のテストVMの`/nix/store`は、ホストのストアを9pで共有したものへtmpfsをoverlayfsで重ねたもので、
# 9pもoverlayfsもidmapped mountに対応しないので、コンテナが起動に失敗します。
# ホストのストアをvirtiofsで共有すると、`/nix/store`はvirtiofsのマウントそのものになります。
# virtiofsはLinux 6.12からidmapped mountに対応しています。
#
# overlayfsを重ねるとidmapped mountできなくなるので、`writableStore`は有効にしないでください。
#
# `virtualisation.useNixStoreImage`でストアをerofsのイメージにしても、idmapped mountはできます。
# しかしイメージはテストのたびに構成のクロージャ全体から作られます。
# bulletのクロージャはモデルの重みを含んで150GiBを超えるので、
# ブートでは読まれないモデルを書き出すだけで、CIのブートテストに10分近くかかっていました。
# virtiofsはホストのストアをそのまま見せるだけなので、クロージャの大きさに時間が左右されません。
#
# nixpkgsは26.11からテストVMの共有を9pからvirtiofsにしています。
# [nixos/qemu-vm: 9p -> virtiofs](https://github.com/NixOS/nixpkgs/pull/552774)
# 26.05には入っていないので、ここでvirtiofsdを自前で起動して同じ形にしています。
# 26.11以降へ上げたら自前の起動は消して、nixpkgsの共有に任せます。
#
# 要るのはコンテナを起動する時だけなので、コンテナを持つホストに限ります。
{ lib, config, ... }:
let
  hostPkgs = config.virtualisation.host.pkgs;
  # QEMUへ渡すデバイスの名前で、ゲストがマウントする時のタグにもします。
  tag = "nix-store";
  # virtiofsdを起動して、QEMUが繋ぐソケットのパスを出力します。
  #
  # VMを起動するスクリプトにはQEMUの前に処理を挟む場所が無いので、
  # QEMUの引数の中のコマンド置換から呼びます。
  # 置換が終わるように、virtiofsdの標準出力は標準エラー出力へ向けます。
  # virtiofsdはQEMUが接続を閉じると終了します。
  #
  # ビルドのサンドボックスの中ではストアの所有者がnobody(65534)に見えるので、
  # ゲストからはrootの所有に見えるように変換します。
  # サンドボックスはストアのパスを1つずつbind mountしていて、
  # それぞれを別のマウントとしてゲストへ知らせる必要は無いので知らせません。
  startVirtiofsd = hostPkgs.writeShellScript "start-nix-store-virtiofsd" ''
    set -eu
    socket=$(mktemp -d)/${tag}.sock
    ${lib.getExe hostPkgs.virtiofsd} \
      --socket-path="$socket" \
      --shared-dir=${builtins.storeDir} \
      --readonly \
      --sandbox=none \
      --seccomp=none \
      --cache=always \
      --no-announce-submounts \
      --translate-uid=host:65534:0:1 \
      --translate-gid=host:65534:0:1 \
      >&2 &
    until [ -S "$socket" ]; do
      if ! kill -0 $! 2>/dev/null; then
        echo "virtiofsd for ${tag} failed to start" >&2
        exit 1
      fi
      sleep 0.1
    done
    echo "$socket"
  '';
in
{
  config = lib.mkIf (config.containers != { }) {
    virtualisation = {
      # 9pでの共有をやめます。
      # 既定値がこれに連動している`writableStore`も偽になり、overlayfsは重なりません。
      mountHostNixStore = false;
      qemu = {
        # vhost-userのデバイスは、ゲストのメモリをvirtiofsdと共有する必要があります。
        enableSharedMemory = true;
        options = [
          "-chardev socket,id=${tag},path=$(${startVirtiofsd})"
          "-device vhost-user-fs-pci,chardev=${tag},tag=${tag}"
        ];
      };
      fileSystems."/nix/store" = {
        device = tag;
        fsType = "virtiofs";
        neededForBoot = true;
        options = [ "ro" ];
      };
    };
    boot.initrd.availableKernelModules = [ "virtiofs" ];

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
