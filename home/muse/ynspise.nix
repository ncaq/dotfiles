# MuseのVMから、seminarの上の作業環境のynspiseへsshで入るための設定。
# ynspiseが何かは`nixos/host/ynspise/README.md`に書いています。
#
# VMの外への直接のTCP接続はプロキシに阻まれるので、
# Forgejo(`git-ssh.nix`)と同じくtailnet用プロキシ経由のCONNECTで届きます。
# プロキシに名前を引かせるので、短い名前ではなくMagicDNSの完全な名前を渡します。
#
# ユーザ名は`home/core/ssh.nix`が他のホストと一緒に決めています。
#
# sshを直接叩く時は、`git-ssh.nix`に書いた通り`-F`で設定ファイルを指定してください。
#
# ホスト鍵はここに宣言していません。
# ynspiseのホスト鍵は最初の起動の時に中で作られるので、作られるまで値が分からないからです。
# 既定の`known_hosts`はMuseのVMでは永続しないので、
# 鍵が作られたら`home/core/ssh.nix`のForgejoと同じ形でここに宣言してください。
{ pkgs, localLib, ... }:
{
  programs.ssh.settings."ynspise" = {
    HostName = "ynspise.${localLib.tailnet}";
    ProxyCommand = "${pkgs.muse-tunnel-connect}/bin/muse-tunnel-connect %h %p";
  };
}
