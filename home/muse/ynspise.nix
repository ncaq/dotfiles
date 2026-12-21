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
{
  lib,
  pkgs,
  config,
  localLib,
  ...
}:
let
  hostName = "ynspise.${localLib.tailnet}";
  # ynspiseのsshdのホスト鍵の公開鍵。
  # ynspiseの最初の起動の時に中で作られたものを、
  # seminarの`/var/lib/ynspise/state/var/lib/sshd-host-keys/`から写しています。
  # ynspiseがホスト鍵を作り直したら、写し直してください。
  # 作る鍵の種類はnixpkgsの既定に任せているので(`nixos/host/ynspise/ssh.nix`)、
  # nixpkgsが既定に種類を足した時は、新しく作られた公開鍵も足してください。
  #
  # ディレクトリにある公開鍵を全て並べて、どの鍵で認証するかはsshの既定の優先順に任せます。
  # 公開鍵のファイルの3つ目の欄は鍵を作った時のコメントなので、種類と鍵の2つの欄だけを使います。
  hostKeyDirectory = ../../nixos/host/ynspise/ssh-host-key;
  knownHostsLineOf =
    name:
    let
      fields = lib.splitString " " (lib.trim (builtins.readFile (hostKeyDirectory + "/${name}")));
    in
    "${hostName} ${lib.elemAt fields 0} ${lib.elemAt fields 1}";
  knownHosts = pkgs.writeText "ynspise-known-hosts" (
    lib.concatLines (
      map knownHostsLineOf (
        lib.filter (lib.hasSuffix ".pub") (lib.attrNames (builtins.readDir hostKeyDirectory))
      )
    )
  );
in
{
  programs.ssh.settings."ynspise" = {
    HostName = hostName;
    ProxyCommand = "${pkgs.muse-tunnel-connect}/bin/muse-tunnel-connect %h %p";
    # ホスト鍵は宣言的に置いたものだけを信用します。
    # 理由は`home/core/ssh.nix`のForgejoの設定に書いています。
    UserKnownHostsFile = toString knownHosts;
    StrictHostKeyChecking = "yes";
  }
  //
    lib.optionalAttrs
      (
        config.local.keyHolder.capabilities.authenticate
        && config.services.gpg-agent.enable
        && config.services.gpg-agent.enableSshSupport
      )
      {
        # 認証副鍵で入るので、gpg-agentのソケットを直接指します。
        # 理由は`home/core/ssh.nix`のForgejoの設定に書いています。
        IdentityAgent = "${config.programs.gpg.homedir}/S.gpg-agent.ssh";
      };
}
